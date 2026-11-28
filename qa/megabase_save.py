"""Run headless checks on a private copy of a supplied save (Linux or WSL).
Never distributes the input save. Pass an output directory outside the public source.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
from zipfile import ZipFile

from compat20_scenarios import mod_list, native_server, stage


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def measurements(lines, runs, ticks):
    headers = [line for line in lines if line.startswith("tick,")]
    if headers != ["tick,wholeUpdate,"] * runs:
        raise ValueError("Unexpected native timing columns")
    samples = []
    for line in lines:
        if re.fullmatch(r"run [0-9]+:", line):
            samples.append([])
        elif match := re.fullmatch(r"t([0-9]+),([0-9]+),", line):
            if not samples and int(match[1]) == 0:
                samples.append([])
            if not samples or int(match[1]) != len(samples[-1]):
                raise ValueError("Non-contiguous native tick samples")
            samples[-1].append(int(match[2])/1_000_000)
    if len(samples) != runs or any(len(row) != ticks for row in samples):
        raise ValueError("Missing wholeUpdate timing samples")
    def summarize(row):
        row = sorted(row)
        return dict(mean_ms=round(sum(row)/len(row),3), p50_ms=round(row[math.ceil(len(row)*.5)-1],3),
            p95_ms=round(row[math.ceil(len(row)*.95)-1],3), p99_ms=round(row[math.ceil(len(row)*.99)-1],3),
            over_60ups_budget=sum(value > 1000/60 for value in row))
    return [summarize(row) for row in samples]


def benchmark(command, save, log, ticks, runs, active):
    with log.open("w") as stream:
        result = subprocess.run([*command, "--benchmark", save, "--benchmark-ticks", str(ticks),
            "--benchmark-runs", str(runs), "--benchmark-verbose", "wholeUpdate"], stdout=stream,
            stderr=subprocess.STDOUT, timeout=1800)
    lines = log.read_text(errors="replace").splitlines()
    if result.returncode:
        print("\n".join(lines[-20:]))
        raise RuntimeError("Engine benchmark failed")
    loaded = sorted(re.findall(r"(?m)^\s*[\d.]+ Checksum of ([^:\n]+): \d+\s*$", "\n".join(lines)))
    expected = ["base", "factorio-enemy-director"] if active else ["base"]
    if loaded != expected:
        raise ValueError(f"Expected {expected} but engine loaded {loaded}")
    sums = [line.split()[-1] for line in lines if line.strip().startswith("checksum:")]
    if len(set(sums)) != 1 or len(sums) != runs:
        raise ValueError("Native run checksums differ or are missing")
    return dict(loaded_mods=loaded, checksums=sums, whole_update=measurements(lines,runs,ticks),
        summaries=[line.strip() for line in lines if "avg:" in line.lower()])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", required=True, type=Path)
    parser.add_argument("--save", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--package", type=Path)
    parser.add_argument("--convert", action="store_true")
    parser.add_argument("--paired", action="store_true", help="Alternate vanilla and loaded mod in each round, without an inference host")
    parser.add_argument("--ticks", type=int, default=600)
    parser.add_argument("--runs", type=int, default=3)
    args = parser.parse_args()
    if args.paired and (args.package is None or args.convert):
        parser.error("--paired requires a package and a benchmark run")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    info = {"save_sha256": sha(args.save), "engine_sha256": sha(args.engine)}
    if args.package:
        info["mod_sha256"] = sha(args.package)
    with tempfile.TemporaryDirectory(prefix="director-megabase-") as temp:
        temp = Path(temp)
        with tarfile.open(args.engine) as archive:
            archive.extractall(temp, filter="data")
        engine = temp / "factorio"
        info["engine"] = subprocess.check_output([engine / "bin/x64/factorio", "--version"], text=True).splitlines()[0]
        print(info["engine"], flush=True)
        command, mods, world, config = stage(engine, temp / "work")
        if args.package:
            with ZipFile(args.package) as archive:
                manifest = json.loads(archive.read(args.package.stem+"/info.json"))
            if manifest["name"] != "factorio-enemy-director":
                raise ValueError("Unexpected mod")
            shutil.copyfile(args.package, mods / args.package.name)
        def select_arm(active):
            mod_list(mods, active=active)
            if (engine/"data/recycler/info.json").is_file():
                listing = mods/"mod-list.json"
                selected = json.loads(listing.read_bytes())
                selected["mods"].append({"name":"recycler","enabled":False})
                listing.write_text(json.dumps(selected),encoding="utf-8")
        select_arm(bool(args.package))
        local_save = world / "saves/input.zip"
        shutil.copyfile(args.save, local_save)
        if args.convert:
            converted = world / "saves/converted.zip"
            log = out / "conversion.log"
            try:
                native_server(command, local_save, config, log, "Saving finished", converted, "/server-save converted")
            except Exception:
                print(log.read_text(errors="replace")[-2600:])
                raise
            shutil.copyfile(converted, out / "converted.zip")
            info["converted_sha256"] = sha(converted)
        else:
            if not (1 <= args.runs <= 20 and 1 <= args.ticks <= 360000):
                raise ValueError("Invalid benchmark duration")
            info.update(runs=args.runs,ticks_per_run=args.ticks)
            if args.paired:
                rows=info["pairs"]=[]
                for run in range(args.runs):
                    order=("vanilla","mod") if run%2==0 else ("mod","vanilla")
                    for arm in order:
                        select_arm(arm=="mod")
                        log=out/f"{run+1}-{arm}.log"
                        row=benchmark(command,local_save,log,args.ticks,1,arm=="mod")
                        rows.append(dict(round=run+1,arm=arm,**row))
                        (out/"result.json").write_text(json.dumps(info,indent=2)+"\n")
                        print(run+1,arm,row["summaries"],flush=True)
                for arm in ("vanilla","mod"):
                    if len({r["checksums"][0] for r in rows if r["arm"]==arm})!=1:
                        raise ValueError("Repeated runs of one arm diverged")
            else:
                info.update(benchmark(command,local_save,out/"benchmark.log",args.ticks,args.runs,bool(args.package)))
                print("\n".join(info["summaries"]),flush=True)
        (out/"result.json").write_text(json.dumps(info,indent=2)+"\n")


if __name__ == "__main__":
    main()
