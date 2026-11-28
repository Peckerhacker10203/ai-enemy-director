"""Measure three compositions and then let the live learner choose at each front."""
import argparse
import hashlib
import json
from pathlib import Path
from shutil import copyfile
import subprocess
from uuid import uuid4
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]

# Hold out complete defensive layouts. A different randomized map seed on this
# deliberately cleared arena would still expose exactly the same experiment.
LAYOUTS = {
    "reference": dict(channel=2),
    "narrow-bank": dict(channel=1, wall_y=1, counterbalance=True),
    "covered-bank": dict(channel=3, gun=[10,5], counterbalance=True),
    "offset-gun": dict(channel=2, gun=[11,-6], wall_y=-4, counterbalance=True),
    "long-bank": dict(channel=4, wall_y=2, counterbalance=True),
}
HOLDOUT = {"offset-gun", "long-bank"}


def lua_table(layout):
    def value(x):
        if x is True:
            return "true"
        if isinstance(x,list):
            return "{" + ",".join(map(str,x)) + "}"
        return str(x)
    return "return {" + ",".join(k + "=" + value(v) for k,v in layout.items()) + "}\n"


def write_comparisons(path, layout, result, provenance):
    rows = []
    for front, outcomes in result["fronts"].items():
        measurements = outcomes["controlled"]
        # Only assign a preference if the same mix wins both balanced blocks.
        # Use the utility actually assigned by the production learner.
        winners = []
        for start in (0, 3):
            scores = sorted(((row["utility"], row["spitters"])
                             for row in measurements[start:start+3]), reverse=True)
            winners.append(scores[0][1] if scores[0][0] - scores[1][0] > .06 else None)
        preference = winners[0] if winners[0] == winners[1] else None
        adaptive = outcomes["adaptive"]
        reference = {row["spitters"]: sum(r["utility"] for r in measurements
                     if r["spitters"] == row["spitters"]) / 2 for row in measurements}
        best = max(reference.values())
        regret = [best - reference[row["spitters"]] for row in adaptive]
        rows.append(dict(schema=2, task="brood-composition", layout=layout, terrain=front,
                         split="holdout" if layout in HOLDOUT else "development",
                         split_group=layout, layout_parameters=LAYOUTS[layout],
                         game=provenance["game"], seed=provenance["seed"], mod_sha256=provenance["mod_sha256"],
                         trials=measurements, adaptive_trials=adaptive, mean_reference_regret=sum(regret)/len(regret),
                         preferred_spitters_of_eight=preference))
    path.write_text("".join(json.dumps(row)+"\n" for row in rows), encoding="utf-8")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def save_json(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def engine(command, logfile):
    with logfile.open("w", encoding="utf-8") as stream:
        subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                       timeout=180, check=True, creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
    return logfile.read_text(encoding="utf-8", errors="replace")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", required=True, type=Path)
    parser.add_argument("--exe", type=Path, required=True, help="Path to Factorio 2.0.77 or 2.1.25 for the corresponding release")
    parser.add_argument("--layout", choices=tuple(LAYOUTS), default="reference")
    args = parser.parse_args()
    folder = ROOT / "out/compat-matched-waves" / uuid4().hex[:12]
    package = args.package.resolve()
    fixture = "director-match-qa"
    exe = args.exe.resolve(strict=True)
    mods = folder/"mods"
    world = folder/"world"
    world.mkdir(parents=True)
    mod = mods/(fixture + "_1.0.0")
    mod.mkdir(parents=True)
    with ZipFile(package) as archive:
        info=json.loads(archive.read(package.stem+"/info.json"))
    director = info["name"]
    if director != "factorio-enemy-director" or package.stem != f"{director}_{info['version']}":
        parser.error("Expected an Enemy Director game mod ZIP.")
    game_data = exe.parents[2]/"data"
    base_version = json.loads((game_data/"base/info.json").read_bytes())["version"]
    series=info["factorio_version"]
    expected={"2.0":"2.0.77", "2.1":"2.1.25"}.get(series)
    if not expected or base_version != expected:
        parser.error(f"The {series} package requires the pinned engine {expected} (found {base_version}).")
    copyfile(package,mods/package.name)
    enabled = ["base", director, fixture]
    save_json(mods/"mod-list.json", {"mods":[{"name":name, "enabled":name in enabled} for name in
                                           enabled+["quality","space-age","elevated-rails"]+(["recycler"] if series=="2.1" else [])]})
    cfg=folder/"config.ini"
    cfg.write_text(f"[path]\nread-data={game_data.as_posix()}\nwrite-data={world.as_posix()}\n"
                   "[other]\nenable-crash-log-uploading=false\n",encoding="utf-8")
    cmd = [exe,"--config",cfg,"--mod-directory",mods]
    save_json(mod / "info.json", dict(name=fixture, version="1.0.0", factorio_version=series,
              title="Matched brood trials", author="QA", dependencies=["base", director]))
    copyfile(Path(__file__).parent / "compat_mods_scenes/matched_waves.lua", mod / "control.lua")
    (mod/"trial-layout.lua").write_text(lua_table(LAYOUTS[args.layout]),encoding="ascii")
    save = folder / "trial.zip"
    print(folder, flush=True)
    engine([*cmd, "--create", save, "--map-gen-seed", "104729"], folder / "create.log")
    log = engine([*cmd, "--benchmark", save, "--benchmark-ticks", "4500"], folder / "engine.log")
    rows = [json.loads(line.partition("MATCHED-WAVES ")[2]) for line in log.splitlines() if "MATCHED-WAVES " in line]
    result, = rows
    run = dict(game=base_version, mod=info["version"], layout=args.layout, seed=104729,
               mod_sha256=digest(package), engine_sha256=digest(exe), **result)
    save_json(folder / "result.json", run)
    for front, winner in (("water", .75), ("dry", .25)):
        controlled = result["fronts"][front]["controlled"]
        adaptive = result["fronts"][front]["adaptive"]
        print(front, [(r["spitters"],r["damage"]) for r in controlled],
              "adaptive", [r["spitters"] for r in adaptive], flush=True)
        assert [r["spitters"] for r in controlled] == [4,6,2,4,6,2]
        assert all(r["biters"] + r["spitters"] == r["spent"] == 8 for r in controlled+adaptive)
        assert all(r["requested"] * 8 == r["spitters"] for r in adaptive)
        assert [r["spitters"] for r in adaptive[:3]] == [4,6,2]
        assert {r["spitters"] for r in adaptive} == {2,4,6}
        if args.layout == "reference":
            assert controlled[-1]["preferred_ranged"] == adaptive[-1]["preferred_ranged"] == winner
    assert result["unseen_front"] == .5 and result["ticks"] == 145
    write_comparisons(folder/"comparisons.jsonl", args.layout, result, run)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run the combat checks without Python optimization (-O).")
    main()
