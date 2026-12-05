"""Run the shipped gameplay scenarios in Wube's Linux 2.1.25 headless engine.

Use Python 3.12+ on Linux or WSL. Supply the official archive from
https://factorio.com/get-download/2.1.25/headless/linux64 and a built game ZIP.
The test creates private maps in the system temporary directory. Reports and
engine logs are copied to --output after each scenario variant finishes.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from uuid import uuid4
from zipfile import ZipFile

from compat20_scenarios import (
    ROOT, PRODUCT, client_package, digest, logged, mod_list, native_server, stage, stage_scenario_modules,
    previous_zip, stage_scenario_prototypes, write_json, install_observer,
)
from engine_model_run import runtime_settings

VERSION = '2.1.25'
ARCHIVE_SHA256 = '78da2f5aa99e9e0af7586d6bf82c04aae91165d53036720dabb26e855688f3ae'


# Unpacks the game ZIP into mods and installs the scenario's control.lua in it as enemy-director-qa; returns the mod folder.
def install_in_mod(mods, directory, package):
    # White-box scenarios need the product's real Lua module scope.
    with ZipFile(package) as archive:
        archive.extractall(mods)
    fixture = mods / package.stem
    shutil.copyfile(directory / 'control.lua', fixture / 'enemy-director-qa.lua')
    with (fixture / 'control.lua').open('a') as control:
        control.write("\nrequire('enemy-director-qa')\n")
    return fixture


def run_variant(engine, scratch, evidence, package, directory, variant, previous=None):
    name = variant['name']
    work = scratch / directory.name / name
    logs = work / 'logs'
    logs.mkdir(parents=True)
    destination = evidence / directory.name / name
    try:
        command, mods, world, server = stage(engine, work)
        qa_name = None
        phases = variant.get('phases', [name])
        # A migration variant writes its checkpoints with the previous game ZIP
        # and loads them with this one, so on_configuration_changed runs.
        migrating = variant.get('previousPackage')
        if migrating and not (variant.get('inMod') and previous and len(phases) > 1):
            raise RuntimeError('previousPackage needs an inMod variant with phases and --previous-package')
        if variant.get('inMod'):
            fixture = install_in_mod(mods, directory, previous if migrating else package)
        else:
            shutil.copyfile(package, mods / package.name)
            qa_name = PRODUCT + '-qa'
            fixture = mods / (qa_name + '_1.0.0')
            fixture.mkdir()
            write_json(fixture / 'info.json', dict(name=qa_name, version='1.0.0', title='Gameplay QA',
                author='QA', factorio_version='2.1', dependencies=['base', PRODUCT+' = '+package.stem.split('_')[-1]]))
            shutil.copyfile(directory / 'control.lua', fixture / 'control.lua')
            stage_scenario_modules(directory, fixture)
        qa_name = stage_scenario_prototypes(directory, mods, qa_name, '2.1')
        knob = fixture / 'enemy-director-qa-phase.lua'
        knob.write_text('return false\n')
        space_age = bool(variant.get('spaceAge'))
        mod_list(mods, qa=qa_name, active=not variant.get('createWithoutMod'), dlc=space_age)
        if variant.get('runtimeGlobalSettings') or variant.get('startupSettings'):
            (mods/'mod-settings.dat').write_bytes(runtime_settings(VERSION, variant.get('runtimeGlobalSettings', {}),
                variant.get('startupSettings')))
        save = world / 'saves' / 'initial.zip'
        logged([*command, '--create', save, '--map-gen-seed', '104729'], logs/'create.log')
        if variant.get('createWithoutMod'):
            mod_list(mods, qa=qa_name, dlc=space_age)
        results = []
        for index, phase in enumerate(phases):
            path = logs / ('test-'+phase+'.log')
            content = logged([*command, '--test-save', save, '--test-arg', phase, '--test-ticks', str(variant.get('ticks', 36000))],
                             path, variant.get('seconds', 180))
            marker = r'(?m)^.*Script @[^:\n]+:\d+: ENEMY-DIRECTOR-PASS '+re.escape(directory.name)+r'\s*$'
            ticks = re.findall(r'(?m)RunTest\.cpp:\d+: Test passed at tick (\d+)\s*$', content)
            if not re.search(marker, content) or len(ticks) != 1:
                raise RuntimeError(f'Missing scenario or engine pass marker in {path.name}')
            results.append(dict(phase=phase, tick=int(ticks[0]), log=f'{directory.name}/{name}/{path.name}'))
            if index + 1 < len(phases):
                next_save = world / 'saves' / ('qa-'+phase+'.zip')
                knob.write_text('return '+json.dumps(phase)+'\n')
                native_server(command, save, server, logs/('save-'+phase+'.log'), 'Saving finished', next_save)
                knob.write_text('return false\n')
                save = next_save
                if migrating and index + 2 == len(phases):
                    shutil.rmtree(fixture)
                    fixture = install_in_mod(mods, directory, package)
                    knob = fixture / 'enemy-director-qa-phase.lua'
                    knob.write_text('return false\n')
                if variant.get('removesProduct') and index + 2 == len(phases):
                    shutil.rmtree(fixture)
                    shutil.copyfile(directory / 'removed.lua', install_observer(mods, '2.1'))
                    mod_list(mods, qa=PRODUCT + '-qa', dlc=space_age)
        if (world/'script-output').is_dir():
            shutil.copytree(world/'script-output', logs/'write-data/script-output')
        return dict(case=directory.name, variant=name, phases=results)
    finally:
        # Live checkpoint log polling stays on the native filesystem, including on WSL.
        shutil.copytree(logs, destination, copy_function=shutil.copyfile)


def main():
    scenarios = sorted(path.parent for path in (ROOT/'qa/scenarios').glob('*/control.lua'))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--package', type=Path, default=client_package('2.1'))
    parser.add_argument('--previous-package', type=Path, action='append', default=[],
                        help='A previous 2.1 game ZIP that writes the checkpoints of migration variants; repeat for each series they name')
    parser.add_argument('--headless-archive', type=Path, default=ROOT/f'out/factorio-headless_linux_{VERSION}.tar.xz')
    parser.add_argument('--output', type=Path, default=ROOT/'out/compat21-gameplay')
    parser.add_argument('--case', choices=[path.name for path in scenarios], action='append', help='Repeat to select scenarios')
    parser.add_argument('--jobs', type=int, choices=range(1, 9), default=3)
    args = parser.parse_args()
    if not sys.platform.startswith('linux'):
        parser.error('The Linux headless engine requires Linux or WSL.')
    for directory in scenarios:
        spec = directory / 'run.json'
        if (args.case and directory.name not in args.case) or not spec.is_file():
            continue
        for variant in json.loads(spec.read_bytes()):
            if variant.get('previousPackage') and not previous_zip(variant, args.previous_package):
                parser.error(f"{directory.name}/{variant['name']} requires --previous-package: {variant['previousPackage']}")
    package = args.package.resolve()
    if digest(args.headless_archive) != ARCHIVE_SHA256:
        parser.error(f'The supplied archive does not match Wube headless {VERSION}.')
    evidence = args.output.resolve() / uuid4().hex[:12]
    evidence.mkdir(parents=True)
    print(evidence, flush=True)
    with tempfile.TemporaryDirectory(prefix='ed-gameplay21-') as tmp:
        scratch = Path(tmp)
        # A concurrent package rebuild must not change the ZIPs partway through the suite.
        snapshot = scratch / package.name
        shutil.copyfile(package, snapshot)
        previous = [scratch / 'previous' / path.name for path in args.previous_package]
        (scratch / 'previous').mkdir()
        for path, copied in zip(args.previous_package, previous):
            shutil.copyfile(path, copied)
        with ZipFile(snapshot) as archive:
            info = json.loads(archive.read(snapshot.stem+'/info.json'))
        if (info['name'], info['factorio_version']) != (PRODUCT, '2.1'):
            parser.error('Supply the Factorio 2.1 edition of Enemy Director.')
        report = dict(archive=snapshot.name, sha256=digest(snapshot), engine_archive=ARCHIVE_SHA256, results=[], failures=[])
        with tarfile.open(args.headless_archive) as archive:
            archive.extractall(scratch, filter='data')
        engine = scratch / 'factorio'
        version = subprocess.check_output([engine/'bin/x64/factorio', '--version'], text=True).splitlines()[0]
        if f'Version: {VERSION} ' not in version:
            raise RuntimeError(f'Unexpected engine: {version}')
        report['engine'] = version
        with ThreadPoolExecutor(args.jobs) as pool:
            jobs = {}
            for directory in scenarios:
                if args.case and directory.name not in args.case:
                    continue
                spec = directory / 'run.json'
                variants = json.loads(spec.read_bytes()) if spec.is_file() else [dict(name=directory.name)]
                for variant in variants:
                    job = pool.submit(run_variant, engine, scratch/'maps', evidence, snapshot, directory, variant,
                        previous_zip(variant, previous))
                    jobs[job] = (directory.name, variant['name'])
            for job in as_completed(jobs):
                case, variant = jobs[job]
                try:
                    report['results'].append(job.result())
                    print('PASS', case, variant, flush=True)
                except Exception as error:
                    report['failures'].append(dict(case=case, variant=variant, reason=str(error)))
                    print('FAIL', case, variant, error, flush=True)
                write_json(evidence/'result.json', report)
    return int(bool(report['failures']))


if __name__ == '__main__':
    raise SystemExit(main())
