"""Measure the Director's own script time in each slot of a supplied save (Linux or WSL).

The save runs on a headless server as fast as the machine can, with the game mod and no inference host. The mod's
profiler writes the time of each slot to the log. Run it on a quiet machine, the times are those of the machine.
Never distributes the input save. Pass an output directory outside the public source.
"""
import argparse
import json
import math
from pathlib import Path
import re
import shutil
import tarfile
import tempfile

from compat20_scenarios import PRODUCT, mod_list, native_server, stage, write_json
from megabase_save import sha

PROBE = PRODUCT + '-qa'
CONTROL = """script.on_init(function()
  remote.call('factorio-enemy-director','profile_phases',true)
  game.speed=1000
  storage.finish=game.tick+%d
end)
script.on_event(defines.events.on_tick,function(event)
  if event.tick~=storage.finish then return end
  log('PHASE-STATUS '..helpers.table_to_json(remote.call('factorio-enemy-director','status')))
  log('PHASES-FINISHED')
end)
"""
SLOT = re.compile(r'work phase (\d) tick (\d+) Duration: ([\d.]+)ms')


def summarize(times):
    times = sorted(times)
    at = lambda share: round(times[math.ceil(len(times) * share) - 1], 3)
    return dict(slots=len(times), mean_ms=round(sum(times) / len(times), 3), p50_ms=at(.5), p95_ms=at(.95),
                p99_ms=at(.99), max_ms=round(times[-1], 3))


def slots(log, ticks):
    """The times of each phase, from a log that holds every slot of the run."""
    phases = {phase: [] for phase in range(4)}
    for phase, _, time in SLOT.findall(log):
        phases[int(phase)].append(float(time))
    if abs(sum(map(len, phases.values())) - ticks / 15) > 1:
        raise ValueError('The log does not hold every slot of the run')
    return phases


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--engine', type=Path, required=True, help='Official Linux headless archive')
    parser.add_argument('--package', type=Path, required=True)
    parser.add_argument('--save', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--ticks', type=int, default=30000)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='director-phases-') as temp:
        temp = Path(temp)
        with tarfile.open(args.engine) as archive:
            archive.extractall(temp, filter='data')
        engine = temp / 'factorio'
        version = json.loads((engine / 'data/base/info.json').read_bytes())['version']
        command, mods, world, server = stage(engine, temp / 'work')
        shutil.copyfile(args.package, mods / args.package.name)
        probe = mods / f'{PROBE}_1.0.0'
        probe.mkdir()
        write_json(probe / 'info.json', dict(name=PROBE, version='1.0.0', title='Phase times', author='QA',
            factorio_version=version.rpartition('.')[0], dependencies=['base', PRODUCT]))
        (probe / 'control.lua').write_text(CONTROL % args.ticks)
        mod_list(mods, qa=PROBE)
        if (engine / 'data/recycler/info.json').is_file():
            listing = json.loads((mods / 'mod-list.json').read_bytes())
            listing['mods'].append(dict(name='recycler', enabled=False))
            write_json(mods / 'mod-list.json', listing)
        save = world / 'saves/input.zip'
        shutil.copyfile(args.save, save)
        try:
            log = native_server(command, save, server, temp / 'run.log', 'PHASES-FINISHED', seconds=3600)
        finally:
            shutil.copyfile(temp / 'run.log', args.output / 'run.log')
    phases = slots(log, args.ticks)
    status = json.loads(re.search(r'PHASE-STATUS (.*)', log)[1])
    every = [time for times in phases.values() for time in times]
    result = dict(engine=version, mod_sha256=sha(args.package), save_sha256=sha(args.save), ticks=args.ticks,
                  mean_ms_per_tick=round(sum(every) / args.ticks, 4), all=summarize(every),
                  phases={phase: summarize(times) for phase, times in phases.items()}, work=status['work'])
    write_json(args.output / 'result.json', result)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
