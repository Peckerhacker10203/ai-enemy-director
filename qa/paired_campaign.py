"""Compare base-only and shipping Dual sessions on one instrumented private save, on Windows.

prepare --factorio EXE --case default|death-world|megabase --output CASE_DIR [--save WORLD.zip]
run --factorio EXE --prepared CASE_DIR --arm vanilla|director --output ARM_DIR
For director add --package GAME_ZIP --host-zip WINDOWS_ZIP --installation MODEL_INSTALL [--dotnet EXE].
Set --generate-only on prepare to generate an untouched preset save for independent free-play benchmarks.
For an older save first use convert --factorio EXE --save SOURCE --output PRIVATE_DIR and pass
PRIVATE_DIR/world/saves/converted.zip to prepare so native scenario migration precedes instrumentation.
"""
import argparse
from contextlib import ExitStack, contextmanager
import hashlib
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import secrets
import shutil
import socket
import struct
import subprocess
import time
from zipfile import BadZipFile, ZipFile

from engine_model_run import runtime_settings
from HostChecks.runtime_fixture import app_command
from live_model_game import game, write_json
from megabase_live import timings
from megabase_save import sha

LOOP = "127.0.0.1"
MODULE = Path(__file__).with_name("paired-campaign-observer.lua")
DIAGNOSTICS = Path(__file__).with_name("paired-standard-diagnostics.lua")
MEGA_DIAGNOSTICS = Path(__file__).with_name("paired-megabase-diagnostics.lua")
MARKER = b"\n-- PAIRED CAMPAIGN OBSERVER\n"


def native_finishes(diagnostics):
    """Each native group finish near the outpost: a group still valid when it finishes gathering attacks; one
    the engine dissolves at that moment arrives invalid and does not. Records from before this rule hold valid
    groups only."""
    return [dict(tick=e["tick"], attack=e.get("valid", True), members=e.get("members"))
            for e in (diagnostics or {}).get("group_events", [])
            if e["event"] == "finished_gathering" and not e.get("script_driven")]


def native_attack_line(finishes):
    """The report's verdict on the native attacks at their finish, read beside the paid hits."""
    if not finishes:
        return "native attack at finish: no (no native group finished gathering)"
    return "native attack at finish: " + ", ".join(
        f"{'yes' if f['attack'] else 'no'} (tick {f['tick']}" + (f", {f['members']} members)" if f["attack"] else ", dissolved)")
        for f in finishes)


def ports(kind, count):
    with ExitStack() as opened:
        sockets = [opened.enter_context(socket.socket(socket.AF_INET, kind)) for _ in range(count)]
        for s in sockets:
            s.bind((LOOP, 0))
        return [s.getsockname()[1] for s in sockets]


def stage(out, exe, director=False):
    data = exe.parents[2] / "data"
    version = json.loads((data / "base/info.json").read_bytes())["version"]
    world = out / "world"
    mods = world / "mods"
    mods.mkdir(parents=True, exist_ok=True)
    (world / "saves").mkdir(exist_ok=True)
    listing = [{"name": "base", "enabled": True}]
    for name in ("space-age", "quality", "elevated-rails", "recycler"):
        if (data / name).is_dir():
            listing.append({"name": name, "enabled": False})
    if director:
        listing.append({"name": "factorio-enemy-director", "enabled": True})
    write_json(mods / "mod-list.json", {"mods": listing})
    ini = out / "config.ini"
    ini.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={world.as_posix()}\n"
                   "[other]\nenable-crash-log-uploading=false\n", encoding="utf-8")
    server = json.loads((data / "server-settings.example.json").read_bytes())
    server.update(name="Local paired campaign measurement", visibility={"public": False, "lan": False},
                  require_user_verification=False, auto_pause=False, autosave_interval=0, non_blocking_saving=False)
    write_json(out / "server.json", server)
    return [str(exe), "--config", str(ini), "--mod-directory", str(mods)], version, mods


def instrument(source, target, ticks, prepare_only, fixture, performance=False, speed=None, mega=False,
               inspection=False, geometry_snapshot=False):
    header = (f"\nlocal paired_window_ticks={ticks}\nlocal paired_prepare_only={str(prepare_only).lower()}"
              f"\nlocal paired_fixture={str(fixture).lower()}\n").encode("ascii")
    if performance:
        header += b"local paired_performance=true\n"
    script = MODULE.read_bytes()
    if speed is not None:
        header += f"local paired_requested_speed={speed}\n".encode("ascii")
        script += b"\n" + DIAGNOSTICS.read_bytes()
    if mega:
        script += b"\n" + MEGA_DIAGNOSTICS.read_bytes()
    if inspection:
        if geometry_snapshot:
            header += b"local paired_megabase_snapshot=true\n"
            script = MEGA_DIAGNOSTICS.read_bytes()
        else:
            script = Path(__file__).with_name("paired-endstate.lua").read_bytes()
    with ZipFile(source) as src, ZipFile(target, "w") as dst:
        scripts = [n for n in src.namelist() if n.endswith("/control.lua") and n.count("/") == 1]
        if len(scripts) != 1:
            raise ValueError("Expected one level control.lua")
        for info in src.infolist():
            if info.filename == scripts[0]:
                original = src.read(info).split(MARKER)[0]
                dst.writestr(info, original + MARKER + header + script + b"\n")
            else:
                with src.open(info) as r, dst.open(info, "w") as w:
                    shutil.copyfileobj(r, w, 1024 * 1024)
    return hashlib.sha256(script).hexdigest()


def extend(args):
    original = args.prepared.resolve()
    src = original / "input.zip"
    meta = json.loads((original / "prepared.json").read_bytes())
    mega = args.command == "extend-megabase"
    if meta["case"] != ("megabase" if mega else "default") or sha(src) != meta["input_sha256"]:
        raise ValueError("Prepared source does not match the case or recorded hash")
    if args.ticks < meta["ticks"] or (not mega and not 1 <= args.speed <= 8):
        raise ValueError("Longer window and speed 1–8 required")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    target = out / "input.zip"
    observer = instrument(src, target, args.ticks, False, not mega, speed=None if mega else args.speed, mega=mega)
    meta.update(short_input_sha256=meta["input_sha256"], input_sha256=sha(target), ticks=args.ticks,
                observer_sha256=observer, requested_speed=1 if mega else args.speed,
                diagnostics_file="paired-megabase.json" if mega else "paired-standard.json",
                diagnostics_sha256=sha(MEGA_DIAGNOSTICS if mega else DIAGNOSTICS))
    def saved_world(z):
        return {i.filename:(i.CRC,i.file_size) for i in z.infolist()
                if not (i.filename.count("/") == 1 and i.filename.endswith("/control.lua"))}
    with ZipFile(src) as initial, ZipFile(target) as extended:
        if saved_world(initial) != saved_world(extended):
            raise ValueError("Instrumenting the long window changed the saved world")
    write_json(out / "prepared.json", meta)
    print("Prepared longer window", meta["input_sha256"], flush=True)


def console(port, password, command):
    def packet(req, typ, msg):
        body = struct.pack("<ii", req, typ) + msg.encode("ascii") + b"\0\0"
        return struct.pack("<i", len(body)) + body
    with socket.create_connection((LOOP, port), timeout=3) as conn, conn.makefile("rb") as stream:
        conn.sendall(packet(1, 3, password))
        for _ in range(2):
            size, = struct.unpack("<i", stream.read(4))
            if not 10 <= size <= 4096:
                raise ValueError("Invalid console frame")
            req, kind = struct.unpack_from("<ii", stream.read(size))
            if kind == 2:
                if req != 1:
                    raise RuntimeError("Private console rejected authentication")
                conn.sendall(packet(2, 2, command))
                return
        raise RuntimeError("Private console did not respond")


def await_output(out, process, name, timeout, *, finished=lambda row: True, sample=None):
    path = out / "world/script-output" / name
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise RuntimeError(f"Private server exited {process.returncode}, see game.log")
        try:
            row = json.loads(path.read_bytes())
        except (OSError, ValueError):
            time.sleep(.1)
            continue
        if sample:
            sample(row)
        if finished(row):
            return row
        time.sleep(.1)
    raise TimeoutError(f"No final {name} in {timeout}s")


def save_as(out, port, password, name, timeout=120):
    target = out / f"world/saves/{name}.zip"
    if target.exists():
        raise ValueError(f"Save already exists: {target}")
    console(port, password, f"/server-save {name}")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if target.exists():
            try:
                with ZipFile(target) as saved:
                    if saved.testzip() is None:
                        return target
            except (OSError, ValueError, BadZipFile):
                pass
        time.sleep(.2)
    raise TimeoutError("Native save did not finish")


def convert(args):
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cmd, version, _ = stage(out, args.factorio.resolve())
    original = args.save.resolve()
    private = out / "world/saves/input.zip"
    shutil.copyfile(original, private)
    port, = ports(socket.SOCK_STREAM, 1)
    password = secrets.token_hex(24)
    result = dict(engine=version, source_sha256=sha(private))
    with game(out, cmd, 0, None, result, rcon_port=port, password=password, supplied_save=private) as server:
        deadline = time.monotonic() + 240
        while time.monotonic() < deadline:
            if server.poll() is not None:
                raise RuntimeError("Native save conversion failed, see game.log")
            if "Starting RCON interface" in (out / "game.log").read_text(errors="replace"):
                break
            time.sleep(.25)
        else:
            raise TimeoutError("No private console during native save conversion")
        converted = save_as(out, port, password, "converted")
    if sha(original) != result["source_sha256"] or result.get("game_exit") != 0:
        raise RuntimeError("Original save integrity or native shutdown failed")
    result["converted_sha256"] = sha(converted)
    write_json(out / "conversion.json", result)
    print(converted, flush=True)


def inspect_save(args):
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cmd, version, mods = stage(out, args.factorio.resolve(), director=bool(args.package))
    if args.package:
        shutil.copyfile(args.package, mods / args.package.name)
    source = args.save.resolve()
    copy = out / "world/saves/inspection.zip"
    observer = instrument(source, copy, 1, False, False, inspection=True, geometry_snapshot=args.megabase_geometry)
    with (out / "inspect.log").open("wb") as log:
        subprocess.run([*cmd, "--benchmark", str(copy), "--benchmark-ticks", "2", "--benchmark-runs", "1"],
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=420,
                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    name = "paired-megabase-snapshot" if args.megabase_geometry else "paired-endstate"
    marker = "PAIRED-MEGABASE-SNAPSHOT " if args.megabase_geometry else "PAIRED-ENDSTATE "
    record = out / "world/script-output" / (name + ".json")
    if record.exists():
        state = json.loads(record.read_bytes())
    else:
        log = (out / "inspect.log").read_text(errors="replace")
        state = json.loads(next(line.split(marker, 1)[1] for line in log.splitlines() if marker in line))
    if args.megabase_geometry:
        state["tick"] = state["census"][0]["tick"]
    state.update(engine=version, save_sha256=sha(source), mod_sha256=sha(args.package) if args.package else None,
                 observer_sha256=observer)
    write_json(out / "snapshot.json", state)
    print("Recorded", version, state["tick"], len(state.get("trace") or []), "trace rows", flush=True)


def prepare(args):
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    cmd, version, _ = stage(out, args.factorio.resolve())
    source = args.save.resolve() if args.save else out / "source.zip"
    source_meta = dict(engine=version, case=args.case, seed=None if args.save else args.seed)
    if not args.save:
        marker = out / "source.json"
        if not source.exists():
            with (out / "create.log").open("wb") as log:
                subprocess.run([*cmd, "--create", str(source), "--preset", args.case, "--map-gen-seed", str(args.seed)],
                               stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180,
                               creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            write_json(marker, {**source_meta, "sha256": sha(source)})
        elif json.loads(marker.read_bytes()) != {**source_meta, "sha256": sha(source)}:
            raise ValueError("Existing source metadata does not match the requested preset and seed")
    if args.generate_only:
        print(source, flush=True)
        return
    target = out / "input.zip"
    if target.exists():
        raise ValueError("Choose a new output directory, input.zip already exists")
    fixture = args.case != "megabase"
    result = dict(**source_meta, original_sha256=sha(source), observer_sha256=sha(MODULE), ticks=args.ticks)
    print("Preparing", args.case, version, flush=True)
    if fixture:
        scripted = out / "prepare.zip"
        instrument(source, scripted, args.ticks, True, True)
        port, = ports(socket.SOCK_STREAM, 1)
        password = secrets.token_hex(24)
        with game(out, cmd, 0, None, result, rcon_port=port, password=password, supplied_save=scripted) as server:
            result["fixture"] = await_output(out, server, "paired-prepared.json", 240)
            prepared = save_as(out, port, password, "paired-prepared")
        instrument(prepared, target, args.ticks, False, True)
    else:
        instrument(source, target, args.ticks, False, False, args.performance)
    if args.performance:
        result["performance_window"] = [600, 1800]
    result.update(input_sha256=sha(target), bytes=target.stat().st_size)
    write_json(out / "prepared.json", result)
    print("Prepared", args.case, result["input_sha256"], flush=True)


@contextmanager
def host_process(args, out, cfg, port, password):
    host_dir = out / "package"
    host_dir.mkdir()
    with ZipFile(args.host_zip) as package:
        for name in ("EnemyDirector.Host.dll", "EnemyDirector.Host.deps.json", "EnemyDirector.Host.runtimeconfig.json"):
            package.extract(name, host_dir)
        manifest = json.loads(package.read("Package.json"))
        if manifest["modSha256"].lower() != cfg["mod_sha256"]:
            raise ValueError("Host ZIP does not match game ZIP")
    dll = host_dir / "EnemyDirector.Host.dll"
    dep = json.loads((args.installation / "active.json").read_bytes())["Current"]
    data = out / "host-data"
    cmd = [*app_command(dll, args.dotnet), "--assets", str((args.installation / dep["Directory"]).resolve()),
           "--data", str(data), "--device", dep["Device"], "--port", str(cfg["host_port"])]
    key = out / "temporary-rcon.key"
    if cfg["engine"].startswith("2.0."):
        key.write_text(password, encoding="ascii")
        cmd.extend(["--legacy-rcon-port", str(port), "--legacy-rcon-password-file", str(key)])
    cfg.update(host_dll_sha256=sha(dll), host_zip_sha256=sha(args.host_zip))
    try:
        with (out / "host-console.log").open("wb") as output:
            proc = subprocess.Popen(cmd, stdout=output, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            try:
                yield proc
            finally:
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=20)
    finally:
        key.unlink(missing_ok=True)


def run(args):
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    live_models = args.arm == "director"
    mod_loaded = args.arm != "vanilla"
    cmd, version, mods = stage(out, args.factorio.resolve(), mod_loaded)
    source = args.prepared / "input.zip"
    meta = json.loads((args.prepared / "prepared.json").read_bytes())
    if version != meta["engine"] or sha(source) != meta["input_sha256"]:
        raise ValueError("Mismatched input")
    # A Windows server can save over the supplied ZIP at shutdown. Each arm owns its copy.
    private_save = out / "world/saves/input.zip"
    shutil.copyfile(source, private_save)
    cfg = dict(arm=args.arm, case=meta["case"], engine=version, seed=meta["seed"], requested_ticks=meta["ticks"],
               fixture_kind="untouched community megabase" if meta["case"] == "megabase" else "prepared starter outpost",
               original_sha256=meta["original_sha256"], input_sha256=meta["input_sha256"], observer_sha256=meta["observer_sha256"])
    if "requested_speed" in meta:
        cfg.update(requested_speed=meta["requested_speed"], short_input_sha256=meta["short_input_sha256"],
                   diagnostics_sha256=meta["diagnostics_sha256"])
    port, = ports(socket.SOCK_STREAM, 1)
    password = secrets.token_hex(24)
    samples = []
    started = time.monotonic()
    def sample(row):
        t = row["elapsed_ticks"]
        if not samples or samples[-1]["ticks"] != t:
            event = {"ticks": t, "wall_seconds": round(time.monotonic() - started, 3)}
            if meta.get("performance_window"):
                state = row.get("director") or {}
                event.update(game_speed=row["game_speed"], roles=state.get("roles"), status=state.get("status"),
                             utc=datetime.now(timezone.utc).isoformat())
            samples.append(event)
    try:
        with ExitStack() as stack:
            host = None
            game_port = None
            if mod_loaded:
                host_port, game_port = ports(socket.SOCK_DGRAM, 2)
                if not live_models:
                    # Own a silent destination for the entire control run so no other host can answer.
                    sink = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
                    sink.bind((LOOP, host_port))
                cfg.update(host_port=host_port, mod_sha256=sha(args.package), difficulty="medium",
                           mode="dual" if live_models else "offline")
                shutil.copy2(args.package, mods / args.package.name)
                (mods / "mod-settings.dat").write_bytes(runtime_settings(version, {"fed-host-port": host_port,
                    "fed-game-port": game_port, "fed-reference-mode": False, "fed-difficulty": "medium", "fed-brain-profile": "off"}))
                if live_models:
                    host = stack.enter_context(host_process(args, out, cfg, port, password))
            server = stack.enter_context(game(out, cmd, 0, game_port, cfg, rcon_port=port, password=password,
                                              supplied_save=private_save))
            def complete(row):
                if host and host.poll() is not None:
                    raise RuntimeError("Private host stopped, see host-console.log")
                return row["complete"] and row["elapsed_ticks"] == meta["ticks"]
            if meta["case"] != "megabase":
                deadline = time.monotonic() + 120
                while time.monotonic() < deadline:
                    try:
                        console(port, password, "/silent-command game.tick_paused=false")
                        # A pristine freeplay save prompts once before accepting its first Lua command.
                        time.sleep(.25)
                        console(port, password, "/silent-command game.tick_paused=false")
                        break
                    except (OSError, ValueError, struct.error):
                        time.sleep(.25)
            cfg["observations"] = await_output(out, server, "paired-campaign.json", 300 + meta["ticks"]/12,
                                              finished=complete, sample=sample)
            if "requested_speed" in meta:
                name = meta.get("diagnostics_file", "paired-standard.json")
                key = "megabase_diagnostics" if name == "paired-megabase.json" else "standard_diagnostics"
                cfg[key] = await_output(out, server, name, 30,
                                                           finished=lambda d: d.get("complete") is True)
                if key == "standard_diagnostics":
                    cfg["native_finishes"] = native_finishes(cfg[key])
        log = (out / "game.log").read_text(errors="replace")
        cfg["loaded_mods"] = sorted(re.findall(r"(?m)^\s*[\d.]+ Checksum of ([^:\n]+): \d+\s*$", log))
        expected = ["base", "factorio-enemy-director"] if mod_loaded else ["base"]
        if cfg["loaded_mods"] != expected or cfg["game_exit"] != 0:
            raise RuntimeError(f"Unexpected mods or shutdown: {cfg['loaded_mods']} / {cfg['game_exit']}")
        if mod_loaded and not live_models:
            state = cfg["observations"]["director"]
            if state["status"] == "ready" or state["reference"] or state["operations"] or any(
                    role.get("applied", 0) for role in state.get("decisions", {}).values()):
                raise RuntimeError("Offline control applied an order or activated the combat reference mode.")
        if live_models:
            log = (out / "host-data/host.log").read_text(errors="replace")
            cfg["models"] = {role: {"file": filename, "sha256": digest, "device": device, "gpu": gpu == "True"}
                             for role, filename, digest, device, gpu in re.findall(
                r"(operation|tactic) ready model=(\S+) sha256=([a-f0-9]{64}) device=(\S+) gpu_offload_verified=(True|False)", log)}
            cfg["inference_timing"] = timings(log)
            if set(cfg["models"]) != {"tactic", "operation"}:
                raise RuntimeError("Missing confirmation of both loaded decision models")
            observed = cfg["observations"].get("director") or {}
            if (observed.get("status") != "ready" or observed.get("reference") is not False or
                    observed.get("roles") != {"tactic": "ready", "operation": "ready", "brain": "off"}):
                raise RuntimeError("In-game Dual roles, live mode or Mother Brain setting did not verify")
        if sha(source) != cfg["input_sha256"]:
            raise ValueError("Canonical prepared save changed during measurement")
        if meta.get("performance_window"):
            first, last = meta["performance_window"]
            checkpoints = [s for s in samples if first <= s["ticks"] <= last]
            if ([s["ticks"] for s in checkpoints] != list(range(first,last+1,600)) or
                    any(s["game_speed"] != 1 for s in checkpoints)):
                raise ValueError("Missing live checkpoints or nonstandard game speed")
            if live_models and any(s["status"] != "ready" or s["roles"] !=
                              {"tactic": "ready", "operation": "ready", "brain": "off"} for s in checkpoints):
                raise ValueError("Both local models must be ready throughout the sampled window")
            elapsed = checkpoints[-1]["wall_seconds"] - checkpoints[0]["wall_seconds"]
            cfg["live_performance"] = {"window": [first,last], "wall_seconds": round(elapsed,3),
                                       "ups": (last-first)/elapsed}
        cfg["success"] = True
    except Exception as exc:
        cfg.update(success=False, error=str(exc))
        raise
    finally:
        cfg["wall_time_samples"] = samples
        warm = [r for r in samples if r["ticks"] >= 600]
        if len(warm) >= 2 and (delta := warm[-1]["wall_seconds"] - warm[0]["wall_seconds"]) > 0:
            cfg["observed_ups_after_warmup"] = (warm[-1]["ticks"] - warm[0]["ticks"]) / delta
        write_json(out / "result.json", cfg)
        print(args.arm, cfg.get("success"), cfg.get("error", ""), flush=True)
        if "native_finishes" in cfg:
            hits = ((cfg.get("observations") or {}).get("director") or {}).get("paid_objective_hits")
            print(f"paid hits: {hits}; {native_attack_line(cfg['native_finishes'])}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    p = subs.add_parser("prepare")
    p.add_argument("--case", required=True, choices=("default", "death-world", "megabase"))
    p.add_argument("--seed", type=int, default=113811)
    p.add_argument("--ticks", type=int, default=10800)
    p.add_argument("--save", type=Path)
    p.add_argument("--generate-only", action="store_true")
    p.add_argument("--performance", action="store_true",
                   help="Verify live UPS at game speed 1 between ticks 600 and 1800 on an unchanged megabase")
    c = subs.add_parser("convert")
    c.add_argument("--save", type=Path, required=True)
    ext = subs.add_parser("extend")
    ext.add_argument("--prepared", type=Path, required=True)
    ext.add_argument("--output", type=Path, required=True)
    ext.add_argument("--ticks", type=int, default=108000)
    ext.add_argument("--speed", type=int, default=8)
    em = subs.add_parser("extend-megabase")
    em.add_argument("--prepared", type=Path, required=True)
    em.add_argument("--output", type=Path, required=True)
    em.add_argument("--ticks", type=int, default=30000)
    inspect = subs.add_parser("inspect")
    inspect.add_argument("--save", type=Path, required=True)
    inspect.add_argument("--package", type=Path, help="Exact game-side mod ZIP for a modded end state")
    inspect.add_argument("--megabase-geometry", action="store_true",
                         help="Measure nearest player buildings for stored operation origins on a saved megabase")
    r = subs.add_parser("run")
    r.add_argument("--arm", required=True, choices=("vanilla", "director-offline", "director"))
    r.add_argument("--prepared", required=True, type=Path)
    for key in ("package", "host-zip", "installation", "dotnet"):
        r.add_argument("--" + key, type=Path)
    for sub in (p, c, r, inspect):
        sub.add_argument("--factorio", type=Path, required=True)
        sub.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "prepare":
        if args.performance and (args.case != "megabase" or args.ticks <= 1800 or args.generate_only):
            parser.error("--performance requires an existing megabase and more than 1800 ticks")
        if (args.case == "megabase") != bool(args.save) or args.ticks < 600:
            parser.error("Only megabase accepts and requires --save; use at least 600 ticks")
        prepare(args)
    elif args.command == "convert":
        convert(args)
    elif args.command in ("extend", "extend-megabase"):
        extend(args)
    elif args.command == "inspect":
        inspect_save(args)
    else:
        if args.arm == "director-offline" and not args.package:
            parser.error("The offline control requires --package")
        if args.arm == "director" and not all((args.package, args.host_zip, args.installation)):
            parser.error("Director requires --package, --host-zip and --installation")
        run(args)


if __name__ == "__main__":
    main()
