"""Cross-check the two public-facing archives and the English artwork on disk."""
import argparse
from collections import Counter
from hashlib import file_digest, sha256
import json
import re
from pathlib import Path, PurePosixPath
import struct
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
APPS = ("EnemyDirector.Host", "EnemyDirector.Setup")
PAYLOAD = {f"{app}.{suffix}" for app in APPS for suffix in ("dll","deps.json","runtimeconfig.json")}
NOTICES = {"Laya-Apache-2.0.txt","Liquid-d1-LFM-Open-License-1.0.txt","llama.cpp-MIT.txt","Third-party-components.txt"}
# The enemy-AI mods both editions declare incompatible, in manifest order.
# Mods that only add enemy types are not on the list.
INCOMPATIBLE = (
    "RampantFixed", "RampantFixedNoDeathLandfillUpdated", "RampantFixedNoDeathLandfill", "Rampant", "enemyracemanager",
    "Pollution_is_the_Solution", "Pollution_is_the_Solution_21Compat", "intelligent-enemy", "ZombieHorde", "more-enemies",
    "hardcorio", "smart-enemy-ai", "advanced-evolution", "compressed-biter-squads", "biter-factions-ng", "BREAM", "Zomtorio",
    "tower-defense-evolution", "tower-defense-evolution-rewrite", "Pheromones", "they-be-biters", "swarmageddon_20",
    "TheOtherInvaders", "EndlessEnemies", "Hive_Mind_Reworked", "corruption", "Nightfall-Continued", "Hive_Commander",
    "real-bug-evolution", "night-raids", "Migration-Paths", "landing-party", "Nightfall", "biter_factions", "Swarmageddon",
    "Hive_Mind", "biter_hunt_group", "sl-biters-rebuild-their-bases", "Hive_Mind_MitchPlay", "Skymageddon", "they-are-biters",
    "heavy-waves", "extra_biter_control", "sl-biters-attack-radar", "territorial-biters", "Enhanced_Biters", "WildNight",
    "Nightmare_Creatures", "Big-Monsters")


def digest(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def png_size(data):
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR"
    return struct.unpack(">II", data[16:24])


def game_archive(game, baseline=None, series="2.0"):
    prefix = game.stem + "/"
    with ZipFile(game) as candidate:
        assert candidate.testzip() is None
        assert all(name.startswith(prefix) and ".." not in PurePosixPath(name).parts for name in candidate.namelist())
        files = {name.removeprefix(prefix): candidate.read(name) for name in candidate.namelist()}
        assert len(files) == len(candidate.namelist())
    manifest = json.loads(files["info.json"])
    target = json.loads((ROOT / "packaging" / f"Factorio-{series}.json").read_bytes())
    shared = json.loads((ROOT / "mod" / "info.json").read_bytes())
    assert target["factorio_version"] == series
    assert manifest == {**shared, **target}, "Incorrect track metadata"
    assert manifest["version"].split(".")[-1] == series.replace(".", "")
    dependencies = manifest["dependencies"]
    assert dependencies[0].startswith(f"base >= {series}."), dependencies[0]
    assert dependencies[1:] == [f"! {name}" for name in INCOMPATIBLE], "Incorrect incompatibilities"
    if series == "2.0":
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
    if series != "2.0":
        # The selected target overrides the three series-dependent fields.
        # The full JSON object (including unchanged descriptive fields) was checked above.
        del expected["info.json"]
    other_track = b"21" if series == "2.0" else b"20"
    sections = re.split(rb"(?m)(?=^-{99}\r?$)", expected["changelog.txt"])
    expected["changelog.txt"] = b"".join(section for section in sections
        if not re.search(rb"(?m)^Version: [0-9]+\.[0-9]+\." + other_track + rb"\r?$", section))
    assert re.match(rb"^-{99}\r?\nVersion: " + re.escape(target["version"].encode()) + rb"\r?\n", files["changelog.txt"])
    assert set(files) == set(expected) | {"info.json"}
    for name, content in expected.items():
        assert files[name] == content, name
    assert manifest["name"] == "factorio-enemy-director"
    locale = files["locale/en/enemy-director.cfg"].decode("utf-8").splitlines()
    assert locale[locale.index("[mod-name]") + 1] == manifest["name"] + "=" + manifest["title"]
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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--factorio-series", choices=("2.0","2.1"), default="2.0")
    parser.add_argument("--stage", type=Path)
    parser.add_argument("--baseline", type=Path, help="Compare Lua files with this earlier game ZIP")
    parser.add_argument("--expect-changed-lua", nargs="*", help="Require exactly these differences from --baseline")
    parser.add_argument("--report", type=Path, help="Write the JSON report to this file")
    args = parser.parse_args()
    info = json.loads((ROOT/"mod/info.json").read_bytes())
    target = json.loads((ROOT/"packaging"/f"Factorio-{args.factorio_series}.json").read_bytes())
    stem, version = info["name"], target["version"]
    if args.stage is None:
        args.stage = ROOT/"out/publication"/version
    game, = (args.stage/"portal").glob("*.zip")
    host, = (args.stage/"windows").glob("*.zip")
    assert game.name == f"{stem}_{version}.zip", game.name
    assert host.name == f"{stem}-host_{version}.zip", host.name
    with ZipFile(host) as archive:
        contract = json.loads(archive.read("Package.json"))
        minimum, = (dep.removeprefix("base >= ") for dep in target["dependencies"] if dep.startswith("base >= "))
        assert (contract["hostVersion"],contract["factorioSeries"],contract["minimumFactorio"]) == (version,args.factorio_series,minimum)
    sums = (host.parent/"SHA256SUMS.txt").read_text(encoding="utf-8-sig").splitlines()
    assert sorted(sums) == sorted(f"{digest(p)}  {p.name}" for p in (game, host)), sums
    result = game_archive(game, args.baseline, args.factorio_series)
    if args.expect_changed_lua is not None:
        if not args.baseline:
            parser.error("--expect-changed-lua requires --baseline")
        assert result["modified_lua"] == sorted(args.expect_changed_lua), result["modified_lua"]
    result.update(windows_archive(host, game))
    gallery = ROOT/"docs/publication/gallery"
    result["gallery"] = {p.name: png_size(p.read_bytes()) for p in gallery.glob("*.png")}
    # Each panel and the page that shows it.
    expected_panels = {"decision-roles.png": ROOT/"README.md", "scouting-loop.png": ROOT/"README.md",
                       "results.png": ROOT/"docs/publication/Testing.md",
                       "assault.png": ROOT/"docs/How-the-director-works.md",
                       "scout-way-home.png": ROOT/"docs/How-the-director-works.md",
                       "megabase-timeline.png": ROOT/"docs/publication/Testing.md"}
    assert set(result["gallery"]) == set(expected_panels), result["gallery"]
    assert all(size == (1280, 720) for size in result["gallery"].values()), result["gallery"]
    for panel, page in expected_panels.items():
        link = (gallery/panel).relative_to(page.parent).as_posix()
        assert f"]({link})" in page.read_text(encoding="utf-8"), (panel, page.name)
    output = json.dumps(result, indent=2)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(output+"\n", encoding="utf-8")
        print(args.report)
    else:
        print(output)
