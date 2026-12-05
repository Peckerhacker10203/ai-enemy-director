"""Compare Factorio's uncapped wholeUpdate cost on unchanged freeplay saves.

Run separately from live servers or model benchmarks. Supply the matching
Windows game executable and release ZIP, and a new private output directory.
Only the game mod runs in the Director arm. Live model timings are a separate test.
"""
import argparse
import json
from pathlib import Path
import shutil
from statistics import mean
from zipfile import ZipFile

from compat20_scenarios import mod_list
from megabase_save import benchmark, sha


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--factorio", type=Path, required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--save", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--case", choices=["default", "death-world", "megabase"], required=True)
    parser.add_argument("--ticks", type=int, default=1200)
    parser.add_argument("--rounds", type=int, default=4)
    args = parser.parse_args()
    if args.ticks < 60 or not 2 <= args.rounds <= 20 or args.rounds % 2:
        parser.error("Supply at least 60 ticks and an even number of rounds from 2 to 20.")
    exe = args.factorio.resolve(strict=True)
    package = args.package.resolve(strict=True)
    save = args.save.resolve(strict=True)
    data = exe.parents[2] / "data"
    version = json.loads((data / "base/info.json").read_bytes())["version"]
    with ZipFile(package) as z:
        manifest = json.loads(z.read(package.stem + "/info.json"))
    if manifest["name"] != "factorio-enemy-director" or manifest["factorio_version"] != version.rsplit(".", 1)[0]:
        parser.error("Select the game ZIP for this Factorio series.")

    folder = args.output.resolve()
    folder.mkdir(parents=True, exist_ok=False)
    mods = folder / "mods"
    mods.mkdir()
    world = folder / "write-data"
    world.mkdir()
    config = folder / "config.ini"
    config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={world.as_posix()}\n", encoding="utf-8")
    cmd = [str(exe), "--config", str(config), "--mod-directory", str(mods)]
    shutil.copyfile(package, mods / package.name)
    source_hash = sha(save)
    report = dict(case=args.case, engine=version, release=manifest["version"], engine_sha256=sha(exe),
                  game_sha256=sha(package), save_sha256=source_hash, rounds=args.rounds,
                  ticks_per_round=args.ticks, inference_host=False, samples=[])
    # A short throwaway run on each arm warms installed data and the save's file cache.
    for n in range(-1, args.rounds):
        order = ("vanilla", "director") if n < 0 or n % 2 == 0 else ("director", "vanilla")
        for arm in order:
            active = arm == "director"
            mod_list(mods, active=active)
            listing = mods / "mod-list.json"
            selection = json.loads(listing.read_bytes())
            if (data / "recycler/info.json").is_file():
                selection["mods"].append(dict(name="recycler", enabled=False))
            listing.write_text(json.dumps(selection), encoding="utf-8")
            warmup = n < 0
            label = "warmup" if warmup else str(n+1)
            row = benchmark(cmd, save, folder / f"{label}-{arm}.log",
                            min(300, args.ticks) if warmup else args.ticks, 1, active)
            if warmup:
                continue
            report["samples"].append(dict(arm=arm, round=n+1, checksum=row["checksums"][0],
                                          loaded_mods=row["loaded_mods"], **row["whole_update"][0]))
            print(version, args.case, n+1, arm, row["whole_update"][0]["mean_ms"], flush=True)
    if sha(save) != source_hash:
        raise RuntimeError("Input save changed during benchmark.")
    for arm in ("vanilla", "director"):
        rows = [row for row in report["samples"] if row["arm"] == arm]
        if len({row["checksum"] for row in rows}) != 1:
            raise RuntimeError(f"The {arm} arm diverged across repeats.")
        report[arm + "_mean_ms"] = round(mean(row["mean_ms"] for row in rows), 4)
    (folder / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
