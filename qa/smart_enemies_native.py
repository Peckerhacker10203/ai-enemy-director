"""Verify native recruitment, group ownership and turret shots with original Smart Enemies ZIPs.

Run on Linux or WSL. Omit --smart to test the standalone director brood families.
Pass any additional installed mod archives through repeated --extra options.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
from uuid import uuid4
from zipfile import ZipFile

from compat20_scenarios import PRODUCT, digest, logged, stage, write_json
from compat_mods_matrix import SERIES_PINS

ROOT = Path(__file__).resolve().parents[1]
SMART = {"2.0": ("10.8.26", "7e8914df0c47101ac9f7d0be067b151813684ea9"),
         "2.1": ("10.9.20", "f11f8c2c77ee512e190ed5a7d3e6a66799fb3591")}
ENGINES = {"2.0": "2.0.77", "2.1": "2.1.25"}


def run(args, work, out):
    with ZipFile(args.package) as archive:
        info = json.loads(archive.read(args.package.stem + "/info.json"))
    series = info["factorio_version"]
    engine = args.engine_root.resolve() if args.engine_root else None
    if engine is None:
        with tarfile.open(args.engine_archive) as archive:
            archive.extractall(work, filter="data")
        engine = work / "factorio"
    command, mods, world, _ = stage(engine, work / "game")
    version = subprocess.check_output([command[0], "--version"], text=True).splitlines()[0]
    assert version.startswith("Version: " + ENGINES[series] + " "), version
    active = {"base", PRODUCT}
    with ZipFile(args.package) as archive:
        archive.extractall(mods)
    # Append only the private observer, preserving normal product handlers.
    folder = mods / args.package.stem
    with (folder / "control.lua").open("a") as product:
        product.write("\nrequire('family-qa')\n")
    shutil.copyfile(ROOT / "qa/compat_mods_scenes/enemy_families.lua", folder / "family-qa.lua")
    if args.smart:
        pin, _ = SMART[series]
        assert args.smart.name == f"smart-enemy-ai_{pin}.zip"
    hashes = {}
    for path in ([args.smart] if args.smart else []) + args.extra:
        name, version = path.stem.rsplit("_", 1)
        with path.open("rb") as stream:
            checksum = hashlib.file_digest(stream, "sha1").hexdigest()
        if path == args.smart:
            assert (version, checksum) == SMART[series], "Unexpected Smart Enemies archive"
        if name in SERIES_PINS[series]:
            assert (version, checksum) == SERIES_PINS[series][name], f"Unpinned partner archive: {path.name}"
        shutil.copyfile(path, mods / path.name)
        active.add(name)
        hashes[path.name] = checksum
    builtins = {"quality", "space-age", "elevated-rails", "recycler"}
    if args.quality:
        active.add("quality")
        if series == "2.1":
            active.add("recycler")
    write_json(mods / "mod-list.json", {"mods": [{"name": n, "enabled": n in active}
               for n in sorted(active | builtins)]})
    save = world / "saves/initial.zip"
    logged([*command, "--create", save, "--map-gen-seed", "104729"], out / "create.log")
    log = logged([*command, "--benchmark", save, "--benchmark-ticks", "3600", "--benchmark-runs", "1"],
                 out / "play.log")
    marker = "DIRECTOR-FAMILY-PASS "
    rows = [json.loads(line.split(marker,1)[1]) for line in log.splitlines() if marker in line]
    assert len(rows) == 1, f"Missing gameplay evidence in {out}/play.log"
    assert set(rows[0]["active"]) == active, "Engine did not load the requested mod set"
    result = dict(engine=version, package=args.package.name, sha256=digest(args.package),
                  active=sorted(active), mod_sha1=hashes, observed=rows[0])
    write_json(out / "report.json", result)
    print(json.dumps(result), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    engine = parser.add_mutually_exclusive_group(required=True)
    engine.add_argument("--engine-archive", type=Path)
    engine.add_argument("--engine-root", type=Path, help="Existing extracted Factorio directory")
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--smart", type=Path)
    parser.add_argument("--extra", type=Path, action="append", default=[])
    parser.add_argument("--quality", action="store_true")
    parser.add_argument("--output", type=Path, default=ROOT / "out/smart-enemies-qa")
    args = parser.parse_args()
    out = args.output.resolve() / uuid4().hex[:12]
    out.mkdir(parents=True)
    print(out, flush=True)
    with tempfile.TemporaryDirectory(prefix="fed-families-") as tmp:
        run(args, Path(tmp), out)


if __name__ == "__main__":
    main()
