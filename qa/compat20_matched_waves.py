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
    parser.add_argument("--exe", type=Path, required=True, help="Path to your Factorio 2.0.77 executable")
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
    if base_version != "2.0.77":
        parser.error(f"The measurements require Factorio 2.0.77 (found {base_version}).")
    copyfile(package,mods/package.name)
    enabled = ["base", director, fixture]
    save_json(mods/"mod-list.json", {"mods":[{"name":name, "enabled":name in enabled} for name in
                                           enabled+["quality","space-age","elevated-rails"]]})
    cfg=folder/"config.ini"
    cfg.write_text(f"[path]\nread-data={game_data.as_posix()}\nwrite-data={world.as_posix()}\n"
                   "[other]\nenable-crash-log-uploading=false\n",encoding="utf-8")
    cmd = [exe,"--config",cfg,"--mod-directory",mods]
    save_json(mod / "info.json", dict(name=fixture, version="1.0.0", factorio_version="2.0",
              title="Matched brood trials", author="QA", dependencies=["base", director]))
    copyfile(Path(__file__).parent / "compat_mods_scenes/matched_waves.lua", mod / "control.lua")
    save = folder / "trial.zip"
    print(folder, flush=True)
    engine([*cmd, "--create", save, "--map-gen-seed", "104729"], folder / "create.log")
    log = engine([*cmd, "--benchmark", save, "--benchmark-ticks", "4500"], folder / "engine.log")
    rows = [json.loads(line.partition("MATCHED-WAVES ")[2]) for line in log.splitlines() if "MATCHED-WAVES " in line]
    result, = rows
    save_json(folder / "result.json", dict(game=base_version, mod=info["version"], seed=104729,
              mod_sha256=digest(package), engine_sha256=digest(exe), **result))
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
        assert controlled[-1]["preferred_ranged"] == adaptive[-1]["preferred_ranged"] == winner
    assert result["unseen_front"] == .5 and result["ticks"] == 145


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run the combat checks without Python optimization (-O).")
    main()
