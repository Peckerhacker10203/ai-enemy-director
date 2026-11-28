"""Replay native hatching and live map pacing against a released ZIP on Linux or WSL.

python3 qa/native_economy_probe.py --package GAME.zip --headless-archive FACTORIO.tar.xz
"""
import argparse
import json
import math
from pathlib import Path
import shutil
import statistics
import subprocess
import tarfile
import tempfile
from uuid import uuid4
from zipfile import ZipFile

from compat20_scenarios import PRODUCT, ROOT, digest, logged, mod_list, stage, write_json
from engine_model_run import runtime_settings

FACTORS = {"map-default": 1, "easy": 1.25, "medium": 1, "hard": .8, "nightmare": .6}
VERSIONS = {"2.0": "2.0.77", "2.1": "2.1.25"}


def birth_intervals(ticks, species):
    assert len(ticks) == len(species)
    samples = {}
    # A native unit's spawning_time_modifier determines the delay after it hatched.
    # The last birth has no observed successor within the measurement window.
    for name, start, end in zip(species, ticks, ticks[1:]):
        samples.setdefault(name, []).append(end-start)
    return {name: {"count": len(times), "median": statistics.median(times)}
            for name, times in samples.items()}


def compare_species(cases):
    presets = ("easy", "medium", "hard", "nightmare")
    comparisons = {}
    for species in sorted(cases["medium"]):
        if any(cases[preset].get(species, {}).get("count", 0) < 3 for preset in presets):
            continue
        intervals = [cases[preset][species]["median"] for preset in presets]
        assert all(a > b for a, b in zip(intervals, intervals[1:])), (species, intervals)
        comparisons[species] = dict(zip(presets, intervals))
    assert comparisons, "Insufficient common species samples across hatching presets"
    return comparisons


def run(engine, info, package, case, work, logs, evolution, ticks):
    command, mods, world, _ = stage(engine, work)
    # Factorio restricts script writes to settings to the mod that owns them.
    # Append the observer to the unmodified product control, as in the live-settings suite.
    with ZipFile(package) as archive:
        archive.extractall(mods)
    scene = mods/package.stem
    series = info["factorio_version"]
    (scene/"native-economy-scene.lua").write_bytes((ROOT/"qa/native-economy-scene.lua").read_bytes())
    (scene/"qa-economy-config.lua").write_text(f"return {{evolution={evolution!r}, ticks={ticks}}}\n", encoding="ascii")
    with (scene/"control.lua").open("a") as control:
        control.write("\nrequire('native-economy-scene')\n")
    mod_list(mods)
    if series == "2.1":
        manifest = mods/"mod-list.json"
        entries = json.loads(manifest.read_bytes())
        entries["mods"].append({"name":"recycler","enabled":False})
        write_json(manifest,entries)
    (mods/"mod-settings.dat").write_bytes(runtime_settings(VERSIONS[series], {}, {"fed-native-hatching":case}))
    save = world/"saves/initial.zip"
    logged([*command, "--create", save, "--map-gen-seed", "104729"], logs/(case+"-create.log"))
    output = logged([*command, "--benchmark", save, "--benchmark-ticks", str(ticks), "--benchmark-runs", "1"],
                    logs/(case+"-benchmark.log"), timeout=max(180, ticks/100))
    record, = [json.loads(line.split("NATIVE-ECONOMY ",1)[1])
               for line in output.splitlines() if "NATIVE-ECONOMY " in line]
    assert record["startup"] == case and math.isclose(record["evolution"], evolution, abs_tol=1e-6)
    assert set(record["mods"]) <= {"core","base",PRODUCT}
    assert record["baseline"] == record["restored"]
    for mode, values in record["live"].items():
        for key, actual in values.items():
            assert math.isclose(actual, record["baseline"][key] * FACTORS[mode], abs_tol=1e-6), (mode,key,actual)
    assert set(record["live"]) == set(FACTORS)-{"map-default"}
    record["median_birth_interval"] = {}
    record["intervals_by_species"] = {}
    for name, births in record["birth_ticks"].items():
        assert len(births) >= 5, (case, name, births)
        record["median_birth_interval"][name] = statistics.median(b-a for a,b in zip(births,births[1:]))
        record["intervals_by_species"][name] = birth_intervals(births, record["birth_species"][name])
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--headless-archive", type=Path, required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=ROOT/"out/native-economy")
    parser.add_argument("--evolution", type=float, default=0.0, help="Fix the native evolution factor for the measurement (0 to 1)")
    parser.add_argument("--ticks", type=int, help="Measurement window per preset (defaults to 7,200 at zero evolution and 24,000 otherwise)")
    args = parser.parse_args()
    if not 0 <= args.evolution <= 1:
        parser.error("Evolution must be between 0 and 1.")
    ticks = args.ticks if args.ticks is not None else 7200 if args.evolution == 0 else 24000
    if ticks < 7:
        parser.error("The measurement must include at least seven ticks.")
    logs = args.output.resolve()/uuid4().hex[:12]
    logs.mkdir(parents=True)
    print(logs, flush=True)
    with tempfile.TemporaryDirectory(prefix="director-native-") as tmp:
        work = Path(tmp)
        snapshot = work/args.package.name
        shutil.copyfile(args.package, snapshot)
        with ZipFile(snapshot) as package:
            info = json.loads(package.read(snapshot.stem+"/info.json"))
        expected = VERSIONS[info["factorio_version"]]
        with tarfile.open(args.headless_archive) as archive:
            archive.extractall(work, filter="data")
        engine = work/"factorio"
        version = subprocess.check_output([engine/"bin/x64/factorio","--version"], text=True).splitlines()[0]
        assert f"Version: {expected} " in version, version
        report = dict(engine=version, package=snapshot.name, sha256=digest(snapshot), seed=104729, evolution=args.evolution, ticks=ticks, cases={})
        for case in FACTORS:
            record = run(engine, info, snapshot, case, work/case, logs, args.evolution, ticks)
            report["cases"][case] = record
            print(case, record["median_birth_interval"], flush=True)
            write_json(logs/"result.json", report)
        baseline = report["cases"]["map-default"]
        report["compared_species"] = {}
        for name in ("biter-spawner","spitter-spawner"):
            for mode, factor in FACTORS.items():
                record=report["cases"][mode]
                for endpoint in ("min","max"):
                    default = baseline["cooldowns"][name][endpoint]
                    assert math.isclose(record["cooldowns"][name][endpoint], default*factor)
            report["compared_species"][name] = compare_species({
                preset: record["intervals_by_species"][name] for preset, record in report["cases"].items()})
            assert report["cases"]["medium"]["birth_ticks"][name] == baseline["birth_ticks"][name]
            assert report["cases"]["medium"]["birth_species"][name] == baseline["birth_species"][name]
        write_json(logs/"result.json", report)
    print("PASS", expected, flush=True)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run the probe without -O to retain assertions.")
    main()
