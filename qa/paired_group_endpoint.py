"""Read the first two native ticks of a saved arm using its original mod list."""
import argparse
import json
import shutil
import subprocess
from pathlib import Path

import paired_campaign as campaign


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--factorio', type=Path, required=True)
    parser.add_argument('--arm', type=Path, required=True)
    parser.add_argument('--observer', type=Path, default=Path(__file__).with_name('paired-group-provenance.lua'))
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    old = args.arm.resolve()
    result = json.loads((old / 'result.json').read_bytes())
    assert result['success']
    source = old / 'world/saves/input.zip'
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cmd, version, mods = campaign.stage(out, args.factorio.resolve(), result['arm'] != 'vanilla')
    assert version == result['engine']
    for filename in (old / 'world/mods').iterdir():
        if filename.is_file():
            shutil.copyfile(filename, mods / filename.name)
    inspector = args.observer.resolve()
    campaign.MEGA_DIAGNOSTICS = inspector
    save = out / 'world/saves/inspection.zip'
    digest = campaign.instrument(source, save, 1, False, False, inspection=True, geometry_snapshot=True)
    log = out / 'inspect.log'
    with log.open('wb') as output:
        subprocess.run([*cmd, '--benchmark', str(save), '--benchmark-ticks', '2', '--benchmark-runs', '1'],
                       stdout=output, stderr=subprocess.STDOUT, check=True, timeout=420,
                       creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
    marker = 'PAIRED-MEGABASE-SNAPSHOT '
    record = json.loads(next(s.split(marker,1)[1] for s in log.read_text(errors='replace').splitlines() if marker in s))
    end = result['observations']['end_tick']
    record.update(engine=version, arm=result['arm'], source_sha256=campaign.sha(source), observer_sha256=digest,
                  loaded_mods=result['loaded_mods'], earlier_cutoff=end, gap_to_first_observed_tick=record['tick']-end)
    campaign.write_json(out / 'snapshot.json', record)
    print('End-save snapshot', version, result['arm'], record['tick'], flush=True)


if __name__ == '__main__':
    main()
