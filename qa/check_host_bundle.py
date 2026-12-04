"""Check a distributed ZIP and optionally install, warm up, repeat and repair it on Windows."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import uuid
import zipfile

from publication_archives import game_archive, windows_archive

ROOT = Path(__file__).resolve().parents[1]
PREVIOUS_MANAGED = {
    "0.3.5": ("7d5483518396ab2f3027460fc1a158f4a1a577acd43dc6535e71cb7f8c1c3d12",
              "86f0488dba592beb5c5e29daf48ea15c8898d366c3769f8d591edc5acd2fdbc7"),
    "0.8.2": ("51a2aeb9fa0804b5dfe0f4fc8745832e6231d150e48d2892099eb9fe29d3090f",
              "4232432a1e844ef24fd05aa77d801b803369a921762c3c7c45f32a8f8aab099e"),
    "0.20.21": ("46765518007cb94c47045e72b192d0ae9c9e2b875cf8870144184a959d1d32c7",
                "a2143b1672fcfdcbf74c41d44928534660720270f67a70bf8a80b44591f408ef"),
}


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def check_contents(bundle):
    with zipfile.ZipFile(bundle) as archive:
        public = "Package.json" in archive.namelist()
        manifest = json.loads(archive.read("Package.json" if public else "Paket.json"))
        client_dir = bundle.parent.parent / "portal" if public else bundle.parent
        client = client_dir / manifest["modFile"]
        managed = "EnemyDirector.Setup.dll" in archive.namelist()
        previous_managed = managed and manifest["hostVersion"] in PREVIOUS_MANAGED
        if previous_managed:
            assert public and (digest(bundle), digest(client)) == PREVIOUS_MANAGED[manifest["hostVersion"]]
        elif managed:
            assert public and windows_archive(bundle, client)["identical_embedded_game"]
        else:
            files = {"EnemyDirector.Host.exe", "EnemyDirector.Setup.exe", ".NET-LICENSE.txt",
                     ".NET-ThirdPartyNotices.txt", client.name}
        if public and not managed:
            files.update(("README.txt", "LICENSE.txt", "Install-and-Play.ps1", "Steam-GameVersion.ps1", "Start.cmd", "Package.json"))
            assert archive.read("LICENSE.txt") == (ROOT / "LICENSE").read_bytes()
            files.update("legal/" + n for n in ("Laya-Apache-2.0.txt","Liquid-d1-LFM-Open-License-1.0.txt",
                         "llama.cpp-MIT.txt","Third-party-components.txt","dotnet-desktop-MIT.txt",
                         "dotnet-runtime-MIT.txt","dotnet-runtime-third-party.txt"))
        elif not public:
            files.update(("Windows-Hinweise.txt", "Spielpaket-Liesmich.txt", "Installieren-und-starten.ps1",
                          "Steam-Spielversion.ps1", "Starten.cmd", "Paket.json"))
        if not managed:
            assert set(archive.namelist()) == files and len(archive.namelist()) == len(files)
        assert archive.testzip() is None
        assert archive.read(client.name) == client.read_bytes()
        assert manifest["modSha256"] == digest(client)
    unified = public and manifest["hostVersion"] == client.stem.rsplit("_", 1)[1]
    if unified:
        assert bundle.name == f"{client.stem.rsplit('_', 1)[0]}-host_{manifest['hostVersion']}.zip"
    expected = {f"{digest(path)}  {path.name}" for path in ((bundle,) if public and not unified else (bundle, client))}
    assert set(bundle.with_name("SHA256SUMS.txt").read_text().splitlines()) == expected
    if previous_managed:
        return client
    if manifest["factorioSeries"] == "2.1" and client.name == "factorio-enemy-director_0.6.1.zip":
        assert digest(client) == "6d028c3adb29572649565fcdc4de9407e374377a4abef5eb0821f4208328c2a2"
        return client
    if not managed:
        with zipfile.ZipFile(client) as archive:
            assert archive.testzip() is None
            assert json.loads(archive.read(client.stem + "/info.json"))["version"] == client.stem.rsplit("_",1)[1]
        return client
    game_archive(client, series=manifest["factorioSeries"])
    with zipfile.ZipFile(client) as archive:
        info = json.loads(archive.read(client.stem + "/info.json"))
    assert f"base >= {manifest['minimumFactorio']}" in info["dependencies"]
    assert client.stem == f"{info['name']}_{info['version']}"
    return client


def wait_models(port):
    # A 0.20 host answers only a hello with the last three fields, a later one ignores them.
    hello = dict(v=1, kind="hello", world="handoff-qa", boot="b:1:1", tick=1, open=True,
                 checkpoint="root", brain="default", experience=True)
    deadline = time.monotonic() + 120
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer:
        peer.bind(("127.0.0.1", 0))
        peer.settimeout(1)
        while time.monotonic() < deadline:
            peer.sendto(json.dumps(hello).encode(), ("127.0.0.1", port))
            try:
                packet = json.loads(peer.recvfrom(1200)[0])
            except ConnectionResetError:
                # Windows delivers an ICMP reset until a newly started process binds its UDP port.
                time.sleep(.2)
                continue
            except socket.timeout:
                continue
            if packet["kind"] == "challenge":
                hello["challenge"] = packet["challenge"]
            else:
                hello.pop("challenge", None)
                hello.update(open=False, session=packet["session"])
                roles = packet["roles"]
                if roles["tactic"] == roles["operation"] == "ready":
                    return {"tactic": roles["tactic"], "operation": roles["operation"]}
            time.sleep(.2)
    raise TimeoutError("Model roles did not become ready on the test installation")


def engine_load(exe, root, mods, client, output):
    write = root / "Spieldaten"
    write.mkdir()
    config = root / "config.ini"
    data = exe.resolve().parents[2] / "data"
    config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={write.as_posix()}\n", encoding="utf-8")
    save = write / "Pruefkarte.zip"
    with output.open("wb") as stream:
        subprocess.run([exe, "--config", config, "--mod-directory", mods, "--create", save,
                        "--map-gen-seed", "104729"], stdout=stream, stderr=subprocess.STDOUT, check=True,
                       creationflags=subprocess.CREATE_NO_WINDOW, timeout=120)
    with zipfile.ZipFile(client) as archive:
        info = json.loads(archive.read(client.stem + "/info.json"))
    expected = f"Loading mod {info['name']} {info['version']} (data.lua)"
    assert save.is_file() and expected in output.read_text(encoding="utf-8", errors="replace")
    return expected


def installed(bundle, client, cache, report, download_d1, factorio, other=None, migrate_from=None, backend=None):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    # Windows allows llama.cpp paths of 259 characters, and a bundle takes about 100 of them, so this name is short. It needs a space.
    with tempfile.TemporaryDirectory(prefix="Spieltest ", dir=report) as temp:
        root = Path(temp)
        files = root / "Ausgepackt"
        host = root / "Modelle"
        mods = root / "Spiel Mods"
        with zipfile.ZipFile(bundle) as archive:
            archive.extractall(files)
        mods.mkdir()
        marker = mods / "mod-list.json"
        base = {"name":"base", "enabled":True}
        foreign = {"name":"another-mod", "enabled":False, "version":"1.2.3"}
        old = ROOT / "out/Spieltest/Mods/factorio-enemy-director_0.4.0.zip"
        if old.is_file():
            shutil.copyfile(old, mods / old.name)
        selected = {"name":"factorio-enemy-director", "enabled":False, "version":"0.4.0"}
        marker.write_text(json.dumps({"mods":[base, foreign, selected]}))
        log = report / "setup-output.log"
        def manifest_for(kit):
            return kit / ("Package.json" if (kit / "Package.json").is_file() else "Paket.json")
        def invoke(*args, kit=files, version=None):
            options = ["-ModVerzeichnis", mods, "-HostVerzeichnis", host, *args]
            if "-OhneSpiel" in args:
                # The previous release may not know the backend; it picks its own.
                if backend and kit == files:
                    options.extend(["-Backend", backend])
                options.extend(["-HostPort", str(port)])
                series = json.loads(manifest_for(kit).read_bytes())["factorioSeries"]
                options.extend(["-Spielversion", version or ("2.0.77" if series=="2.0" else "2.1.25")])
            launcher = kit / "Install-and-Play.ps1"
            if launcher.is_file():
                public_flags = {"-ModVerzeichnis":"-ModDirectory", "-HostVerzeichnis":"-HostDirectory",
                                "-ImportVerzeichnis":"-ImportDirectory", "-OhneSpiel":"-HostOnly",
                                "-Spielversion":"-GameVersion", "-Aktion":"-Action",
                                "Stoppen":"Stop", "Diagnose":"Diagnostics", "Spielen":"Play"}
                options = [public_flags.get(flag, flag) for flag in options]
            else:
                launcher = kit / "Installieren-und-starten.ps1"
            cmd = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
                   launcher, *options]
            with log.open("ab") as stream:
                subprocess.run(cmd, cwd=mods, stdout=stream, stderr=stream, check=True, timeout=300,
                               env=process_env)
        def slot():
            return json.loads((host / "active.json").read_text())["Current"]
        def cache_stamps():
            return {p.name: (p.stat().st_size, p.stat().st_mtime_ns) for p in (host / "cache").iterdir()}
        managed = (files / "EnemyDirector.Setup.dll").is_file()
        dotnet = ROOT / "out/dotnet/dotnet.exe"
        if managed and not dotnet.is_file():
            installed_runtime = os.environ.get("DIRECTOR_TEST_DOTNET") or shutil.which("dotnet")
            if not installed_runtime:
                raise RuntimeError("Install the .NET 10 Desktop Runtime or set DIRECTOR_TEST_DOTNET")
            dotnet = Path(installed_runtime).resolve(strict=True)
        process_env = {k:v for k,v in os.environ.items() if k.upper() != "PSMODULEPATH"}
        if managed:
            process_env["DOTNET_ROOT_X64"] = str(dotnet.parent)
        try:
            if managed:
                setup = [dotnet, files / "EnemyDirector.Setup.dll"]
                experimental_host = [dotnet, files / "EnemyDirector.Host.dll"]
                receipt = host / "data/acknowledged-host-notices.txt"
                def notice(*args):
                    return subprocess.run([*setup, "--check-project-notice", "--root", host, *args],
                                          capture_output=True, timeout=20)
                assert notice().returncode == 2 and not receipt.exists()
                assert notice("--decline-project-notice").returncode == 2 and not host.exists()
                assert subprocess.run([*experimental_host, "--data", host/"data"], capture_output=True,
                                      timeout=10).returncode == 2 and not host.exists()
                retired = subprocess.run([*experimental_host, "--data", host/"data", "--model-mode", "compact"],
                                         capture_output=True, timeout=10)
                assert retired.returncode == 1 and b"--model-mode is gone" in retired.stderr and not host.exists()
                for entrypoint in (setup, experimental_host):
                    shown = subprocess.check_output([*entrypoint, "--show-project-notice"], timeout=20)
                    assert shown.decode("utf-8-sig").split() == (files/"Host-notice.txt").read_text(encoding="utf-8").split()
                before = marker.read_bytes()
                try:
                    invoke("-DeclineProjectNotice", "-Offline", "-OhneSpiel")
                except subprocess.CalledProcessError:
                    pass
                else:
                    raise AssertionError("Declining the notice did not stop the launcher")
                assert not host.exists() and marker.read_bytes() == before and not (mods / client.name).exists()
                old_slot = None
                if migrate_from:
                    assert check_contents(migrate_from)
                    old = root / "Previous host"
                    with zipfile.ZipFile(migrate_from) as archive:
                        archive.extractall(old)
                    assert manifest_for(old).name == "Package.json"
                    previous_notice = old / "Host-notice.txt"
                    old_options = []
                    if previous_notice.is_file():
                        old_options.append("-AcceptProjectNotice")
                    else:
                        assert (old/"EnemyDirector.Host.exe").is_file()
                        receipt.parent.mkdir(parents=True)
                        (receipt.parent/"accepted-dotnet-license.sha256").write_text(digest(old/".NET-LICENSE.txt"))
                    invoke(*old_options, "-Offline", "-ImportVerzeichnis", cache, "-OhneSpiel", kit=old)
                    old_slot = slot()
                    old_stamps = cache_stamps()
                    assert wait_models(port) == {"tactic":"ready", "operation":"ready"}
                    shared_notice = previous_notice.is_file() and previous_notice.read_bytes() == (files/"Host-notice.txt").read_bytes()
                    assert notice().returncode == (0 if shared_notice else 2)
                    profile_path = host / "data/profiles.json"
                    profile = json.dumps([{"id":"upgrade-test","baseUrl":"http://127.0.0.1:1/v1",
                                           "model":"fixture","contextTokens":8192,"timeoutSeconds":8,"vision":False}]).encode()
                    profile_path.write_bytes(profile)
                assert notice("--accept-project-notice").returncode == 0
                assert digest(files/"Host-notice.txt") in receipt.read_text().splitlines()
                stamp = receipt.stat().st_mtime_ns
                assert notice().returncode == 0 and receipt.stat().st_mtime_ns == stamp
                receipt.write_text("0"*64)
                assert notice().returncode == 2 and notice("--accept-project-notice").returncode == 0
            elif (files / "Package.json").is_file():
                # Exercise first-use decisions only in this temporary QA installation.
                setup = files / "EnemyDirector.Setup.exe"
                receipt = host / "data/accepted-dotnet-license.sha256"
                def terms(*args):
                    return subprocess.run([setup, "--terms", "--root", host, *args],
                                          capture_output=True, timeout=20)
                assert terms().returncode == 2 and not receipt.exists()
                assert terms("--decline-dotnet-terms").returncode == 2 and not host.exists()
                direct = subprocess.run([files / "EnemyDirector.Host.exe", "--data", host / "data"],
                                        capture_output=True, timeout=10)
                assert direct.returncode == 2 and not host.exists()
                for binary in (setup, files / "EnemyDirector.Host.exe"):
                    shown = subprocess.check_output([binary, "--show-dotnet-terms"], timeout=20)
                    assert b"MICROSOFT SOFTWARE LICENSE TERMS" in shown.upper()
                before = marker.read_bytes()
                try:
                    invoke("-DeclineDotNetTerms", "-Offline", "-OhneSpiel")
                except subprocess.CalledProcessError:
                    pass
                else:
                    raise AssertionError("Declining the terms did not stop the launcher")
                assert not host.exists() and marker.read_bytes() == before and not (mods / client.name).exists()
                assert terms("--accept-dotnet-terms").returncode == 0
                assert receipt.read_text() == digest(files / ".NET-LICENSE.txt")
                stamp = receipt.stat().st_mtime_ns
                assert terms("--interactive").returncode == 0 and receipt.stat().st_mtime_ns == stamp
                receipt.write_text("0" * 64)
                assert terms().returncode == 2
                assert terms("--accept-dotnet-terms").returncode == 0
            if download_d1:
                command = [dotnet, files / "EnemyDirector.Setup.dll"] if managed else [files / "EnemyDirector.Setup.exe"]
                probe = subprocess.run([*command, "--probe"],
                                       capture_output=True, check=True, timeout=30)
                assets = json.loads(probe.stdout)["files"]
                inputs = root / "Teilimport"
                inputs.mkdir()
                for asset in assets:
                    if asset["Name"] != "d1-2B-Q4_K_M.gguf":
                        path = inputs / asset["Name"]
                        try:
                            path.hardlink_to(cache / asset["Name"])
                        except OSError:
                            shutil.copyfile(cache / asset["Name"], path)
                invoke("-ImportVerzeichnis", inputs, "-OhneSpiel")
            else:
                # An old call with a model mode gets a message and goes on.
                invoke("-Offline", "-ImportVerzeichnis", cache, "-OhneSpiel", "-ModelMode", "compact")
                assert b"ignores -ModelMode" in log.read_bytes()
            first = slot()
            stamps = cache_stamps()
            if managed and migrate_from:
                state = json.loads((host/"active.json").read_bytes())
                assert state["Previous"] == old_slot and old_slot != first
                assert old_stamps.items() <= stamps.items() and profile_path.read_bytes() == profile
            assert "ModelMode" not in first
            assert {"d1-2B-Q4_K_M.gguf"} == {
                p.name for p in (host / first["Directory"] / "weights").iterdir()}
            assert (mods / client.name).read_bytes() == client.read_bytes()
            installed_at = (mods / client.name).stat().st_mtime_ns
            # StartHost launches the process asynchronously. Check its idle marker
            # before sending the first map handshake that starts the model.
            host_log = host / "data/host.log"
            deadline = time.monotonic() + 30
            while not (host_log.is_file() and "model idle" in host_log.read_text()):
                if time.monotonic() >= deadline:
                    raise TimeoutError("Installed host did not reach idle before map handshake")
                time.sleep(.1)
            roles = wait_models(port)
            if managed and migrate_from:
                def rollback():
                    subprocess.run([*setup,"--rollback","--root",host], check=True,
                                   capture_output=True, timeout=90)
                rollback()
                invoke("-Aktion","Spielen","-Offline","-OhneSpiel")
                assert slot() == old_slot
                assert wait_models(port) == roles and cache_stamps() == stamps
                rollback()
                invoke("-Aktion","Spielen","-Offline","-OhneSpiel")
                assert slot() == first and wait_models(port) == roles
                assert profile_path.read_bytes() == profile
                mode = json.loads((host/"host-start.json").read_bytes())
                assert Path(mode["ModDirectory"]).resolve() == mods.resolve() and mode["Port"] == port
            invoke("-Offline", "-OhneSpiel")
            assert slot() == first and cache_stamps() == stamps
            invoke("-Aktion", "Stoppen")
            (host / first["Directory"] / "runtime.sha256").write_text("damaged QA copy")
            if managed:
                (host / first["Directory"] / "EnemyDirector.Host.deps.json").write_text("damaged QA copy")
            invoke("-Offline", "-OhneSpiel")
            fixed = slot()
            assert fixed["Directory"] != first["Directory"] and fixed["Backend"] == first["Backend"]
            assert cache_stamps() == stamps and (mods / client.name).stat().st_mtime_ns == installed_at
            current_version = client.stem.rsplit("_",1)[1]
            assert json.loads(marker.read_text())["mods"] == [base, foreign, dict(selected, enabled=True, version=current_version)]
            assert wait_models(port) == roles
            assert "d1 ready model=d1-2B-Q4_K_M.gguf" in host_log.read_text()
            invoke("-Aktion", "Diagnose")
            support = json.loads(next(host.glob("Diagnos*-*.json")).read_text())
            assert support["backend"] == first["Backend"] and support["runtime"] == "b12973"
            if other:
                second_client = check_contents(other)
                second = root / "Anderer Spielzweig"
                second.mkdir()
                with zipfile.ZipFile(other) as archive:
                    archive.extractall(second)
                original = json.loads(manifest_for(files).read_bytes())
                alternate = json.loads(manifest_for(second).read_bytes())
                original_series, second_series = original["factorioSeries"], alternate["factorioSeries"]
                assert {original_series, second_series} == {"2.0", "2.1"}
                kits = {original_series:(files,client), second_series:(second,second_client)}
                marker_before = marker.read_bytes()
                for kit, version in ((kits["2.0"][0], "2.0.76"), (kits["2.1"][0], "2.1.24")):
                    try:
                        invoke("-Aktion", "Spielen", "-OhneSpiel", "-Offline", kit=kit, version=version)
                    except subprocess.CalledProcessError:
                        assert slot() == fixed and marker.read_bytes() == marker_before
                    else:
                        raise AssertionError(f"Setup accepted unsupported Factorio {version}")
                last_target = client
                for version in (alternate["minimumFactorio"], "2.1.26", original["minimumFactorio"]):
                    series = version.rsplit(".",1)[0]
                    kit, target = kits[series]
                    invoke("-Aktion", "Spielen", "-OhneSpiel", "-Offline", kit=kit, version=version)
                    # A launch can remove the downloads of the host before the previous one.
                    assert cache_stamps().items() <= stamps.items()
                    current = host / slot()["Directory"]
                    for name in ("EnemyDirector.Host.dll", "EnemyDirector.Host.deps.json", "EnemyDirector.Host.runtimeconfig.json"):
                        assert digest(current / name) == digest(kit / name)
                    mode = json.loads((host / "host-start.json").read_bytes())
                    use_console = series == "2.0"
                    assert mode == {"LegacyRcon":use_console, "Port":port, "LegacySeries":series if use_console else None,
                                    "ModDirectory":str(mods.resolve())}
                    if use_console:
                        config = host / ("factorio-" + series + "-host") / "config.ini"
                        assert "local-rcon-socket=127.0.0.1:61346" in config.read_text(encoding="utf-8-sig")
                    selected_mode = next(m for m in json.loads(marker.read_bytes())["mods"] if m["name"]=="factorio-enemy-director")
                    assert selected_mode["version"] == target.stem.split("_")[-1]
                    assert digest(mods / target.name) == digest(target)
                    if last_target != target:
                        backup = mods.with_name(mods.name + ".enemy-director-archive")
                        assert not (mods / last_target.name).exists()
                        assert any(digest(path) == digest(last_target) for path in backup.rglob(last_target.name))
                    last_target = target
                    assert wait_models(port) == roles
        finally:
            if (host / "active.json").exists():
                invoke("-Aktion", "Stoppen")
        # Windows can hold the libraries of a stopped model for a moment.
        deadline = time.monotonic() + 15
        while host.exists():
            try:
                shutil.rmtree(host)
            except PermissionError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(.2)
        mode = "fresh isolated install with d1 HTTPS download" if download_d1 else "fresh isolated install from pinned offline imports"
        game = engine_load(factorio, root, mods, client, report / "factorio-load.log") if factorio else None
        return dict(mode=mode, backend=first["Backend"], factorio_mod=game,
                    device=first["Device"], roles=roles, verified_cache_assets=len(stamps), reused_slot=True,
                    repaired_from_same_cache=True, shared_mod_bytes=True, support_export=True, stopped=True,
                    tested_component_terms=(files / "Package.json").is_file() and not managed,
                    tested_project_notice=managed, migrated_legacy_slot=bool(migrate_from),
                    previous_host_sha256=digest(migrate_from) if migrate_from else None,
                    verified_profile_preservation=bool(migrate_from),
                    verified_legacy_rollback_and_return=bool(migrate_from),
                    switched_series_and_back=bool(other))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("--install-from", type=Path, help="run installation and local GPU warm-up with pinned source files")
    parser.add_argument("--download-d1", action="store_true", help="leave d1 out of the imports and exercise its actual pinned HTTPS download")
    parser.add_argument("--backend", choices=("cpu","vulkan","cuda-13.5","cuda-12.4"), help="pin the same backend for installation and repair")
    parser.add_argument("--factorio", type=Path, help="verify activation and upgrade in a private map made by the installed Factorio")
    parser.add_argument("--other-series-zip", type=Path, help="switch the installed host to the other release and back with both mod ZIPs present")
    parser.add_argument("--migrate-from", type=Path, help="install the previous published host in an isolated profile before upgrading")
    args = parser.parse_args()
    archive = args.zip.resolve()
    client = check_contents(archive)
    result = dict(host_sha256=digest(archive), mod_sha256=digest(client), verified_contents=True)
    report = ROOT / "out" / "handoff-checks" / uuid.uuid4().hex[:12]
    report.mkdir(parents=True)
    if args.install_from:
        result.update(installed(archive, client, args.install_from.resolve(), report, args.download_d1, args.factorio,
                                args.other_series_zip, args.migrate_from.resolve() if args.migrate_from else None,
                                args.backend))
    evidence = report / "report.json"
    evidence.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(evidence, json.dumps(result, ensure_ascii=False))
