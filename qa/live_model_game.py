"""Private Windows QA: Factorio UDP -> two real local System One models -> group damage."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import struct
import subprocess
import time
from uuid import uuid4

from probe_models import MODELS, decide as warmup, device_evidence, digest, http, worker
if os.name == 'nt':
    import windows_test_console


ROOT = Path(__file__).resolve().parents[1]
LOOPBACK = "127.0.0.1"


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2), encoding="utf-8")


def stage(folder, factorio, session, bridge_port):
    data = factorio.parents[2] / "data"
    world = folder / "world"
    mod = world / "mods" / "live-model-qa_1.0.0"
    mod.mkdir(parents=True)
    for directory in ("field", "campaign", "inference", "compat"):
        shutil.copytree(ROOT / "mod" / directory, mod / directory)
    shutil.copyfile(ROOT / "qa/model-game/control.lua", mod / "control.lua")
    (mod / "qa-config.lua").write_text(
        f'return {{port={bridge_port},session="{session}"}}\n', encoding="ascii")
    write_json(mod / "info.json", {"name": "live-model-qa", "version": "1.0.0",
               "title": "Private live model QA", "author": "QA", "factorio_version": "2.1",
               "dependencies": ["base >= 2.1.25"]})
    disabled = ["quality", "space-age", "recycler", "elevated-rails"]
    write_json(mod.parent / "mod-list.json", {"mods": [
        {"name": name, "enabled": name not in disabled} for name in ["base", "live-model-qa", *disabled]]})
    ini = folder / "config.ini"
    ini.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={world.as_posix()}\n", encoding="utf-8")
    settings = json.loads((data / "server-settings.example.json").read_text(encoding="utf-8"))
    settings.update(name="Private local model QA", visibility={"public": False, "lan": False},
                    require_user_verification=False, auto_pause=False, autosave_interval=0)
    write_json(folder / "server.json", settings)
    return [str(factorio), "--config", str(ini), "--mod-directory", str(mod.parent)]


def stop_game(port, password):
    # Windows headless Factorio does not consume redirected standard input.
    # Source RCON uses length-prefixed little-endian id/type/body/NUL/NUL frames.
    def frame(request, kind, body):
        payload = struct.pack("<ii", request, kind) + body.encode("ascii") + b"\0\0"
        return struct.pack("<i", len(payload)) + payload

    with socket.create_connection((LOOPBACK, port), timeout=3) as connection:
        connection.sendall(frame(1, 3, password))
        with connection.makefile("rb") as stream:
            for _ in range(2):
                size, = struct.unpack("<i", stream.read(4))
                if not 10 <= size <= 4096:
                    raise ValueError("Invalid RCON authentication response")
                request, kind = struct.unpack_from("<ii", stream.read(size))
                if kind == 2:
                    if request != 1:
                        raise ValueError("RCON authentication failed")
                    connection.sendall(frame(2, 2, "/quit"))
                    return
    raise ValueError("Missing RCON authentication response")


@contextmanager
def game(folder, command, seed, port, report, *, rcon_port=None, password=None, supplied_save=None, create_timeout=90):
    save = supplied_save or folder / "initial.zip"
    if supplied_save is None:
        with (folder / "create.log").open("wb") as output:
            created = subprocess.run([*command, "--create", str(save), "--map-gen-seed", str(seed)],
                                     stdout=output, stderr=subprocess.STDOUT, cwd=folder,
                                     timeout=create_timeout, creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        report["create_exit"] = created.returncode
        created.check_returncode()
    if rcon_port is None:
        with socket.socket() as reservation:
            reservation.bind((LOOPBACK, 0))
            rcon_port = reservation.getsockname()[1]
    password = password or secrets.token_hex(24)
    # Use a normal numbered loopback port, like a hosted game.
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as multiplayer:
        multiplayer.bind((LOOPBACK, 0))
        multiplayer_port = multiplayer.getsockname()[1]
    launch = [*command, "--start-server", str(save), "--server-settings", str(folder / "server.json"),
              "--bind", LOOPBACK, "--port", str(multiplayer_port),
              "--rcon-bind", f"{LOOPBACK}:{rcon_port}", "--rcon-password", password]
    if port is not None:
        launch.extend(["--enable-lua-udp", str(port)])
    with (folder / "game.log").open("wb") as output:
        if os.name == 'nt':
            server = windows_test_console.start_server(launch, folder, output)
        else:
            server = subprocess.Popen(launch, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, cwd=folder)
        try:
            yield server
        finally:
            if server.poll() is None:
                try:
                    stop_game(rcon_port, password)
                    if os.name == 'nt' and server.poll() is None:
                        windows_test_console.wake_server(server)
                    server.wait(45)
                except (OSError, ValueError, struct.error, subprocess.TimeoutExpired) as exc:
                    if os.name == 'nt':
                        server.stdin.close()  # The controller terminates only its own private server.
                    else:
                        server.terminate()
                    server.wait(10)
                    report["shutdown_error"] = type(exc).__name__
            if os.name == 'nt' and not server.stdin.closed:
                server.stdin.close()
            report["game_exit"] = server.returncode


def await_packet(sock, server, session, kind, timeout, retry=None):
    deadline = time.monotonic() + timeout
    next_send = 0
    while time.monotonic() < deadline:
        if server.poll() is not None:
            raise RuntimeError(f"Factorio exited ({server.returncode}), see game.log")
        if retry and time.monotonic() >= next_send:
            data, port = retry
            sock.sendto(json.dumps(data).encode("ascii"), (LOOPBACK, port))
            next_send = time.monotonic() + 0.5
        try:
            wire, address = sock.recvfrom(4096)
        except TimeoutError:
            continue
        if address[0] != LOOPBACK or len(wire) >= 4096:
            continue
        packet = json.loads(wire)
        if packet.get("session") == session and packet.get("kind") == kind:
            return packet
    raise TimeoutError(f"Timed out waiting for Factorio {kind}; see game.log")


def choose(port, scene, prompt, options):
    request = {"state": scene, "questions": {"next": {
        "type": "choice", "instructions": prompt, "criteria": options}}}
    start = time.perf_counter()
    answer = http(port, "/v1/systemone", request, timeout=45)["answers"]["next"]
    choice = answer["choice"]
    if choice not in options:
        raise ValueError(f"System One returned an unknown choice {choice!r}")
    return {"request": request, "choice": choice, "latency_ms": round((time.perf_counter()-start)*1000, 2)}


def decide(ports, observation):
    candidates = observation["targets"]
    if (len(candidates) != 2 or len({t["id"] for t in candidates}) != 2 or
        observation["event_entity"] not in {t["id"] for t in candidates} or
        observation["event"] != "script_raised_built"):
        raise ValueError("Expected a build event and two individually identified radar candidates")
    targets = dict(zip(("first", "second"), candidates))
    options = {key: f"Attack the observed radar {t['id']} at ({t['x']}, {t['y']}), "
                    f"{t['distance']:.1f} tiles away, {t['health']} health." for key, t in targets.items()}
    operation = choose(ports["operation"], "A biter squad has observed two hostile radars on clear ground.",
                       "Which radar should the squad target to damage enemy surveillance quickly?", options)
    target = targets[operation["choice"]]
    tactic = choose(ports["tactic"], f"The biter squad is {target['distance']:.1f} tiles from the selected "
                   f"radar {target['id']}. Both approaches are open.",
                   "Which approach should the squad use to damage that radar?",
                   {"direct": "Attack the selected radar directly across clear ground.",
                    "waypoint": "Stage at a clear intermediate point, then attack the same radar."})
    return target, operation, tactic


def run(args, folder, session, report):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as bridge:
        bridge.bind((LOOPBACK, 0))
        bridge.settimeout(0.25)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
            reservation.bind((LOOPBACK, 0))
            game_port = reservation.getsockname()[1]
        command = stage(folder, args.factorio.resolve(), session, bridge.getsockname()[1])
        report["weights"] = {}
        for role, (filename, expected) in MODELS.items():
            actual = digest(args.weights / filename)
            if actual != expected:
                raise ValueError(f"Digest mismatch for {filename}")
            report["weights"][role] = {"filename": filename, "sha256": actual}
        with game(folder, command, report["map_seed"], game_port, report) as process:
            hello = await_packet(bridge, process, session, "hello", 60)
            report["handshake"] = hello
            print(f"Factorio handshake at tick {hello['tick']}; loading both workers", flush=True)
            with ExitStack() as stack:
                ports = {}
                report["workers"] = {}
                for role, (filename, _) in MODELS.items():
                    port, startup = stack.enter_context(worker(args.server.resolve(), (args.weights/filename).resolve(),
                                                               role, args.device, folder))
                    ports[role] = port
                    report["workers"][role] = {"startup_s": startup}
                for role, port in ports.items():
                    report["workers"][role]["resident_id"] = http(port, "/v1/models")["data"][0]["id"]
                with ThreadPoolExecutor(max_workers=2) as pool:
                    warm = {role: pool.submit(warmup, port, role) for role, port in ports.items()}
                    for role, future in warm.items():
                        _, ms = future.result()
                        report["workers"][role]["warmup_ms"] = round(ms, 2)
                ready = {"session": session, "kind": "ready"}
                obs = await_packet(bridge, process, session, "observation", 20, (ready, game_port))
                if obs["group"] != hello["group"] or obs["observed_tick"] <= hello["tick"]:
                    raise ValueError("Observation does not follow the active group handshake")
                report["observation"] = obs
                header = {"session": session, "kind": "choice", "request": obs["request"],
                          "generation": 1, "group": obs["group"]}
                invalid = dict(header, target=-1, tactic="direct")
                rejected = await_packet(bridge, process, session, "rejected", 5, (invalid, game_port))
                if (rejected["request"] != obs["request"] or rejected["reason"] != "unknown-target"
                    or rejected["generation"] != 0):
                    raise AssertionError("Unknown target changed the group's order")
                report["negative_control"] = rejected
                target, operation, tactic = decide(ports, obs)
                answered = time.perf_counter()
                report["decisions"] = {"operation": operation, "tactic": tactic}
                choice = dict(header, target=target["id"], tactic=tactic["choice"])
                accepted = await_packet(bridge, process, session, "accepted", 10, (choice, game_port))
                report["answer_to_command_ack_ms"] = round((time.perf_counter()-answered)*1000, 2)
                if any(accepted[k] != choice[k] for k in ("request", "group", "target", "tactic")):
                    raise AssertionError("Group command does not match model choices")
                report["observation_to_command_ticks"] = accepted["selected_tick"] - obs["observed_tick"]
                result = await_packet(bridge, process, session, "hit", 45)
                report["applied"] = result
                if (result["request"] != choice["request"] or result["group"] != choice["group"] or
                    result["target"] != choice["target"] or result["tactic"] != choice["tactic"] or
                    result["entity"] != "radar" or result["damage"] <= 0 or result["health_after"] >= target["health"] or
                    not obs["observed_tick"] <= result["selected_tick"] <= result["attack_tick"] <= result["hit_tick"]):
                    raise AssertionError("Game damage does not match the two models' accepted choices")
                print(f"Radar {result['target']} took {result['damage']} damage at tick {result['hit_tick']}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--factorio", type=Path, default=os.environ.get("FACTORIO_EXE"),
                        help="Path to Factorio, also accepted via FACTORIO_EXE")
    parser.add_argument("--server", type=Path, default=ROOT/"out/llama-b11960-vulkan/llama-server.exe")
    parser.add_argument("--weights", type=Path, default=ROOT/"out/model-cache")
    parser.add_argument("--device", default="Vulkan0")
    args = parser.parse_args()
    if not args.factorio:
        parser.error("Pass --factorio or set FACTORIO_EXE")
    session = uuid4().hex
    folder = ROOT/"out/live-model-game"/session[:12]
    folder.mkdir(parents=True)
    print(folder, flush=True)
    report = {"session": session, "device_requested": args.device, "map_seed": secrets.randbelow(2**31)}
    start = time.perf_counter()
    try:
        run(args, folder, session, report)
        if report["game_exit"] != 0:
            raise RuntimeError(f"Factorio did not exit cleanly: {report['game_exit']}")
        for role in MODELS:
            lines = (folder / f"{role}.log").read_text(encoding="utf-8", errors="replace").splitlines()
            report["workers"][role].update(device_evidence(lines, args.device))
        report["result"] = "passed"
    except Exception as exc:
        report["result"], report["error"] = "failed", str(exc)
        raise
    finally:
        report["elapsed_s"] = round(time.perf_counter()-start, 3)
        write_json(folder/"result.json", report)


if __name__ == "__main__":
    main()
