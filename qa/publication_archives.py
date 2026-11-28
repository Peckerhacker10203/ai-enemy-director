"""Cross-check the two public-facing archives and the English artwork on disk."""
import argparse
from collections import Counter
from hashlib import file_digest, sha256
import json
from pathlib import Path, PurePosixPath
import struct
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
APPS = ("EnemyDirector.Host", "EnemyDirector.Setup")
PAYLOAD = {f"{app}.{suffix}" for app in APPS for suffix in ("dll","deps.json","runtimeconfig.json")}
NOTICES = {"Laya-Apache-2.0.txt","Liquid-d1-LFM-Open-License-1.0.txt","llama.cpp-MIT.txt","Third-party-components.txt"}


def digest(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def png_size(data):
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR"
    return struct.unpack(">II", data[16:24])


def game_archive(game, baseline=None):
    prefix = game.stem + "/"
    with ZipFile(game) as candidate:
        assert candidate.testzip() is None
        assert all(name.startswith(prefix) and ".." not in PurePosixPath(name).parts for name in candidate.namelist())
        files = {name.removeprefix(prefix): candidate.read(name) for name in candidate.namelist()}
        assert len(files) == len(candidate.namelist())
    manifest = json.loads(files["info.json"])
    if tuple(map(int, manifest["factorio_version"].split("."))) < (2, 1):
        unsupported = [dep for dep in manifest["dependencies"] if dep.lstrip().startswith("+")]
        assert not unsupported, f"Mod Portal rejects recommended dependencies before Factorio 2.1: {unsupported}"
    changed = None
    if baseline:
        with ZipFile(baseline) as old:
            previous = {name.partition("/")[2]: old.read(name) for name in old.namelist() if name.endswith(".lua")}
        current = {name: data for name, data in files.items() if name.endswith(".lua")}
        changed = sorted(name for name in current.keys() | previous.keys()
                         if current.get(name) != previous.get(name))
    assert {Path(n).suffix for n in files} == {".json", ".lua", ".cfg", ".txt", ".png"}
    assert {n.split("/")[1] for n in files if n.startswith("locale/")} == {"en"}
    assert files["LICENSE.txt"] == (ROOT/"LICENSE").read_bytes()
    assert png_size(files["thumbnail.png"]) == (144, 144)
    expected = {path.relative_to(ROOT/"mod").as_posix(): path.read_bytes()
                for path in (ROOT/"mod").rglob("*") if path.is_file()}
    assert files == expected
    assert manifest["name"] == "factorio-enemy-director"
    return dict(mod_sha256=digest(game), entries=len(files), modified_lua=changed,
                extensions=dict(Counter(Path(n).suffix for n in files)))


def windows_archive(host, game):
    with ZipFile(host) as archive:
        assert archive.testzip() is None
        assert archive.read(game.name) == game.read_bytes()
        contract = json.loads(archive.read("Package.json"))
        assert contract["modFile"] == game.name and contract["modSha256"].lower() == digest(game)
        assert archive.read("LICENSE.txt") == (ROOT/"LICENSE").read_bytes()
        for file in NOTICES:
            assert archive.read("legal/" + file) == (ROOT/"packaging/legal"/file).read_bytes()
        root_files = {"Start.cmd","Install-and-Play.ps1","Steam-GameVersion.ps1","README.txt",
                      "LICENSE.txt","Package.json","Host-notice.txt",game.name}
        assert sorted(archive.namelist()) == sorted(root_files | PAYLOAD | {"legal/" + n for n in NOTICES})
        for file,source in {"Host-notice.txt":"Host-notice.txt", "Start.cmd":"Start.cmd",
                "Install-and-Play.ps1":"Install-and-Play.ps1","Steam-GameVersion.ps1":"Steam-GameVersion.ps1",
                "README.txt":"Windows-Host-Guide.txt"}.items():
            assert archive.read(file) == (ROOT/"packaging"/source).read_bytes()
        for app in APPS:
            deps = json.loads(archive.read(app + ".deps.json"))
            project = app + "/" + contract["hostVersion"]
            assert set(deps["libraries"]) == {project} and deps["libraries"][project]["type"] == "project"
            assert deps["targets"][deps["runtimeTarget"]["name"]] == {project: {"runtime": {app + ".dll": {}}}}
            options = json.loads(archive.read(app + ".runtimeconfig.json"))["runtimeOptions"]
            frameworks = options["frameworks"] if "frameworks" in options else [options["framework"]]
            names = ["Microsoft.NETCore.App"] + (["Microsoft.WindowsDesktop.App"] if app.endswith("Setup") else [])
            assert options["tfm"] == "net10.0" and "includedFrameworks" not in options
            assert [f["name"] for f in frameworks] == names and all(f["version"].startswith("10.0.") for f in frameworks)
        return dict(windows_sha256=digest(host), payload={name:sha256(archive.read(name)).hexdigest()
                    for name in sorted(PAYLOAD)}, first_party_license=True, third_party_notice_files=len(NOTICES),
                    identical_embedded_game=True)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run the verifier without Python optimization (-O).")
    info = json.loads((ROOT/"mod/info.json").read_bytes())
    stem, version = info["name"], info["version"]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, default=ROOT/"out/publication"/version)
    parser.add_argument("--baseline", type=Path, help="Compare Lua files with this earlier game ZIP")
    parser.add_argument("--expect-changed-lua", nargs="*", help="Require exactly these differences from --baseline")
    parser.add_argument("--report", type=Path, help="Write the JSON report to this file")
    args = parser.parse_args()
    game, = (args.stage/"portal").glob("*.zip")
    host, = (args.stage/"windows").glob("*.zip")
    assert game.name == f"{stem}_{version}.zip", game.name
    assert host.name == f"{stem}-host_{version}.zip", host.name
    with ZipFile(host) as archive:
        assert json.loads(archive.read("Package.json"))["hostVersion"] == version
    sums = (host.parent/"SHA256SUMS.txt").read_text(encoding="utf-8-sig").splitlines()
    assert sorted(sums) == sorted(f"{digest(p)}  {p.name}" for p in (game, host)), sums
    result = game_archive(game, args.baseline)
    if args.expect_changed_lua is not None:
        if not args.baseline:
            parser.error("--expect-changed-lua requires --baseline")
        assert result["modified_lua"] == sorted(args.expect_changed_lua), result["modified_lua"]
    result.update(windows_archive(host, game))
    pictures = (ROOT/"docs/publication/gallery").glob("*.png")
    result["gallery"] = {p.name: png_size(p.read_bytes()) for p in pictures}
    expected_panels = {"decision-roles.png", "reserve-order.png", "learning-from-a-front.png"}
    assert set(result["gallery"]) == expected_panels, result["gallery"]
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for panel in expected_panels:
        assert f"](docs/publication/gallery/{panel})" in readme, panel
    output = json.dumps(result, indent=2)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(output+"\n", encoding="utf-8")
        print(args.report)
    else:
        print(output)
