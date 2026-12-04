"""Play the war map (qa/scenarios/war-map) in several arms and write one JSON for each run.

Run under Linux or WSL with Python 3.12+, one call for each engine:
python3 qa/war_runs.py --engine HEADLESS.tar.xz --package GAME_ZIP --output RESULTS --arm base --arm alone --seeds 1-12

For each seed the base game alone makes the map and saves it. Every arm starts from this one save,
so no arm can have other nests, defences or terrain. A run that is already in the output folder is
not played again, so a stopped call can be started once more. A run of other inputs stops the call.
"""
import argparse
from collections import namedtuple
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tarfile
import tempfile
from threading import Condition
import time
from zipfile import ZipFile

import compat20_scenarios as engine20
import compat21_scenarios as engine21
from compat20_scenarios import PRODUCT, ROOT, digest, logged, native_server, stage, write_json
from engine_model_run import runtime_settings

SCENE = ROOT / 'qa/scenarios/war-map'
MOD = 'war-map'
ENGINES = {engine.ARCHIVE_SHA256: engine.VERSION for engine in (engine20, engine21)}
TICKS = 60000

# director: the mod is installed. settings: what differs from its defaults.
# speed: the game speed, with 1000 as fast as the machine can. An arm that asks
# a model needs 1, or the answers come late in game time.
Arm = namedtuple('Arm', 'director settings speed', defaults=({}, 1000))
ARMS = dict(
    base=Arm(director=False),
    alone=Arm(director=True),
)


def numbers(text):
    first, _, last = text.partition('-')
    return list(range(int(first), int(last or first) + 1))


def scene_digest():
    total = hashlib.sha256()
    for path in sorted(SCENE.glob('*.lua')):
        total.update(path.name.encode() + b'\0' + path.read_bytes())
    return total.hexdigest()


class Places:
    """At most `jobs` games at once, and one while the file `quiet` exists."""
    def __init__(self, jobs, quiet=None):
        self.jobs, self.quiet, self.taken, self.change = jobs, quiet, 0, Condition()

    def limit(self):
        return 1 if self.quiet and self.quiet.exists() else self.jobs

    def __enter__(self):
        with self.change:
            while self.taken >= self.limit():
                self.change.wait(5)
            self.taken += 1

    def __exit__(self, *_):
        with self.change:
            self.taken -= 1
            self.change.notify_all()


def install(mods, series, ticks, speed, package=None, settings=None, version=None):
    """The scene as a mod, and the Director only where a package is given. Nothing else but the base game loads."""
    scene = mods / f'{MOD}_1.0.0'
    shutil.copytree(SCENE, scene, ignore=shutil.ignore_patterns('run.json'))
    write_json(scene / 'info.json', dict(name=MOD, version='1.0.0', title='War map', author='QA',
        factorio_version=series, dependencies=['base', '? ' + PRODUCT]))
    (scene / 'config.lua').write_text(f'return {{ticks={ticks},speed={speed}}}\n')
    names = {'base': True, MOD: True, 'space-age': False, 'quality': False, 'elevated-rails': False, 'recycler': False}
    if package:
        shutil.copyfile(package, mods / package.name)
        names[PRODUCT] = True
    if settings:
        (mods / 'mod-settings.dat').write_bytes(runtime_settings(version, settings))
    write_json(mods / 'mod-list.json', dict(mods=[dict(name=n, enabled=on) for n, on in names.items()]))


def start_save(engine, work, series, ticks, seed):
    command, mods, world, _ = stage(engine, work)
    install(mods, series, ticks, 1)
    save = world / 'saves/start.zip'
    logged([*command, '--create', save, '--map-gen-seed', str(seed)], work / 'create.log')
    return save


def world_digest(save):
    """The saved world without the dates of the archive."""
    total = hashlib.sha256()
    with ZipFile(save) as archive:
        for name in sorted(archive.namelist()):
            if Path(name).name.startswith('level.dat'):
                total.update(Path(name).name.encode() + archive.read(name))
    return total.hexdigest()


def play(engine, work, save, arm, inputs, package, timeout):
    command, mods, world, server = stage(engine, work)
    series = inputs['engine'].rpartition('.')[0]
    install(mods, series, inputs['ticks'], arm.speed, package if arm.director else None, arm.settings, inputs['engine'])
    start = world / 'saves/start.zip'
    shutil.copyfile(save, start)
    began = time.monotonic()
    native_server(command, start, server, work / 'run.log', 'WAR-RUN-FINISHED ', seconds=timeout)
    seconds = round(time.monotonic() - began, 1)
    record = json.loads((world / 'script-output/war.json').read_bytes())
    loaded = {name for name in record['mods'] if name != 'base'}
    if loaded != ({MOD, PRODUCT} if arm.director else {MOD}):
        raise RuntimeError(f'Unexpected mods in the run: {sorted(loaded)}')
    return dict(**inputs, wall_seconds=seconds, start_world_sha256=world_digest(save), run=record)


def play_seed(engine, scratch, output, seed, names, places, inputs, package, timeout):
    """Every arm of one seed that the output folder does not hold yet."""
    played, save = [], None
    for name in names:
        arm = ARMS[name]
        wanted = dict(**inputs, arm=name, seed=seed, mod_sha256=digest(package) if arm.director else None,
                      settings=arm.settings)
        target = output / f"{inputs['engine']}-{name}-{seed:04d}.json"
        if target.exists():
            done = json.loads(target.read_bytes())
            if any(done.get(key) != value for key, value in wanted.items()):
                raise ValueError(f'{target.name} is a run of other inputs, choose a new output folder')
            continue
        work = scratch / f'{seed}-{name}'
        try:
            with places:
                save = save or start_save(engine, scratch / f'{seed}-start', inputs['engine'].rpartition('.')[0],
                                          inputs['ticks'], seed)
                result = play(engine, work, save, arm, wanted, package, timeout)
        except Exception:
            for log in (scratch / f'{seed}-start/create.log', work / 'run.log'):
                if log.exists():
                    (output / 'failed').mkdir(exist_ok=True)
                    shutil.copyfile(log, output / 'failed' / f"{inputs['engine']}-{name}-{seed:04d}-{log.name}")
            raise
        finally:
            shutil.rmtree(work, ignore_errors=True)
        partial = target.with_suffix('.part')
        partial.write_text(json.dumps(result, separators=(',', ':')), encoding='utf-8')
        partial.replace(target)
        run = result['run']
        print(f"{target.stem}: {run['destroyed']['total']} buildings, value {run['value']['total']:.0f}, "
              f"{run['inside']['main']['value']:.0f} of it inside the main place, {run['inside']['outposts']['value']:.0f} inside outposts, "
              f"{run['aliens']['lost']} units lost, {result['wall_seconds']:.0f} s", flush=True)
        played.append(target)
    shutil.rmtree(scratch / f'{seed}-start', ignore_errors=True)
    return played


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--engine', type=Path, required=True, help='Official Linux headless archive')
    parser.add_argument('--package', type=Path, help='Built game ZIP of the same series, for arms with the mod')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--arm', action='append', choices=ARMS, required=True)
    parser.add_argument('--seeds', type=numbers, required=True, help='One number or a range such as 1-12')
    parser.add_argument('--ticks', type=int, default=TICKS)
    parser.add_argument('--jobs', type=int, default=3, help='Games side by side')
    parser.add_argument('--quiet-file', type=Path, help='While this path exists, only one game runs')
    parser.add_argument('--timeout', type=int, default=3600, help='Seconds for one run')
    args = parser.parse_args()
    if not sys.platform.startswith('linux'):
        parser.error('The Linux headless engine requires Linux or WSL.')
    if args.ticks < 600 or args.ticks % 600:
        parser.error('--ticks must be a multiple of 600, the interval of the samples')
    archive = digest(args.engine)
    if archive not in ENGINES:
        parser.error('The archive is none of the supported official engines.')
    if any(ARMS[name].director for name in args.arm) and not args.package:
        parser.error('An arm with the mod needs --package')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    inputs = dict(engine=ENGINES[archive], engine_sha256=archive, scene_sha256=scene_digest(), ticks=args.ticks)
    failures = 0
    with tempfile.TemporaryDirectory(prefix='fed-war-') as temp:
        scratch = Path(temp)
        package = scratch / args.package.name if args.package else None
        if package:
            # A rebuild must not change the package between two runs.
            shutil.copyfile(args.package, package)
        with tarfile.open(args.engine) as files:
            files.extractall(scratch, filter='data')
        places = Places(args.jobs, args.quiet_file)
        with ThreadPoolExecutor(args.jobs) as pool:
            jobs = {pool.submit(play_seed, scratch / 'factorio', scratch, output, seed, args.arm, places, inputs, package,
                                args.timeout): seed for seed in args.seeds}
            for job in as_completed(jobs):
                try:
                    job.result()
                except Exception as error:
                    failures += 1
                    print(f'FAILED seed {jobs[job]}: {error}', flush=True)
    return int(bool(failures))


if __name__ == '__main__':
    raise SystemExit(main())
