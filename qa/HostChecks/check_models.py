"""End-to-end decision and idle-unload check using only the Windows host and llama.cpp."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import time
from uuid import uuid4

from front_load import utc_ns
from runtime_fixture import app_command, seed_runtime_fixture


def run(args):
    evidence = args.output / uuid4().hex[:12]
    evidence.mkdir(parents=True)
    seed_runtime_fixture(args.host, evidence)
    env = os.environ.copy()
    timing_file = evidence.resolve() / "http-timings.csv"
    if args.http_timing:
        env.update(DOTNET_STARTUP_HOOKS=str(args.http_timing.resolve()), FED_QA_HTTP_TIMINGS=str(timing_file))
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer:
        peer.bind(("127.0.0.1", 0))
        peer.settimeout(0.5)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reserved:
            reserved.bind(("127.0.0.1", 0))
            target = reserved.getsockname()
        host = subprocess.Popen([*app_command(args.host), "--server", str(args.server.resolve()),
                                 "--weights", str(args.weights.resolve()), "--data", str(evidence.resolve()),
                                 "--lease-seconds", "8", "--device", args.device, "--port", str(target[1]),
                                 *(["--model-mode", "compact"] if args.model_mode=="compact" else [])], env=env)
        def send(kind, **fields):
            peer.sendto(json.dumps(dict(v=1, kind=kind, world="fixture", **fields), separators=(",", ":")).encode(), target)

        def read(deadline):
            while time.monotonic() < deadline:
                try:
                    return json.loads(peer.recvfrom(1200)[0])
                except (ConnectionResetError, socket.timeout):
                    if host.poll() is not None:
                        raise RuntimeError(f"Host exited {host.returncode}")
                    return None
            return None

        try:
            started = time.monotonic()
            deadline = started + 210
            hello = dict(boot="fixture-boot", checkpoint="root", experience=False, brain="off", tick=0)
            while time.monotonic() < deadline:
                send("hello", **hello)
                status = read(deadline)
                if status and status["kind"] == "challenge":
                    hello["challenge"] = status["challenge"]
                    continue
                if status and "session" in status:
                    hello.pop("challenge", None)
                    hello["session"] = status["session"]
                if status and status["roles"]["tactic"] == status["roles"]["operation"] == "ready":
                    break
                time.sleep(0.25)
            else:
                raise RuntimeError(f"Workers did not become ready. Evidence: {evidence}")
            cold = time.monotonic() - started
            assert status.get("modelMode","dual") == args.model_mode
            token = status["session"]
            cases = [
                ("tactic", "A biter squad is assigned to attack the radar. A car is moving away "
                 "three times faster than the squad. The unreachable car has already passed.",
                 "resume", {"resume": "Resume the reachable radar mission.", "chase": "Chase the faster departing car."}),
                ("operation", "A biter squad must reach the east radar. North is blocked by water. "
                 "South crosses clear ground directly to the radar.", "south",
                 {"north": "Use the blocked northern corridor.", "south": "Use the known open southern corridor."}),
            ]
            results = {}
            single_windows = {}
            for i, (role, state, reference, options) in enumerate(cases):
                packet = dict(session=token, group="squad", generation=1, tick=10, expires=370,
                              request=f"r{i}", role=role, state=state,
                              options=[dict(id=k, label=v) for k, v in options.items()])
                started = time.monotonic()
                sent_ns = utc_ns()
                send("observe", **packet)
                deadline = started + 6
                answer = None
                while time.monotonic() < deadline and answer is None:
                    answer = read(deadline)
                assert answer and answer["kind"] == "choice" and answer["session"] == token, answer
                assert answer["request"] == packet["request"] and answer["option"] in options and answer["role"] == role
                # The role's median inference time, from which the mod sizes its question capacity.
                assert type(answer.get("medianMs")) is int and answer["medianMs"] > 0, answer
                single_windows[role] = (sent_ns, utc_ns())
                results[role] = dict(choice=answer["option"], reference=reference, latency_ms=round((time.monotonic()-started)*1000, 1))
                send("observe", **packet)
                assert read(time.monotonic()+1) == answer, "Duplicate request should replay the same valid choice"
                changed = dict(packet, options=[dict(id="local", label="Keep the current order.")])
                send("observe", **changed)
                assert read(time.monotonic()+1) is None, "Mask changed: cached choice must not be replayed"
                send("observe", **dict(packet, request="stale", generation=0, tick=5))
                assert read(time.monotonic()+1) is None, "Stale generation received a choice"
            load_result = None
            missed_front_deadlines = 0
            if args.purpose_menus:
                from purpose_cases import run_purpose
                purpose = run_purpose(send, read, token, args.mod_zip)
                (evidence / "purpose.json").write_text(json.dumps(purpose, indent=2), encoding="utf-8")
            if args.load:
                from load_cases import run_bursts
                load_result = run_bursts(send, read, token)
                (evidence / "load.json").write_text(json.dumps(load_result, indent=2), encoding="utf-8")
            if args.front_load:
                from front_load import run_fronts
                fronts = run_fronts(send, read, token, args.front_load, args.mod_zip)
                (evidence / "fronts.json").write_text(json.dumps(fronts, indent=2), encoding="utf-8")
                if args.http_timing:
                    services = [(port, start*100, duration*100) for port,start,duration in
                                (map(int,line.split(",")) for line in timing_file.read_text().splitlines())]
                    def in_window(window):
                        return [(port,start,duration) for port,start,duration in services
                                if window[0] <= start and start+duration <= window[1]]
                    ports = {}
                    for role,window in single_windows.items():
                        [(port, _, _)] = in_window(window)
                        ports[port] = role
                    if args.model_mode=="compact":
                        assert len(ports)==1
                        ports={next(iter(ports)):"shared"}
                    else:
                        assert len(ports)==2
                    timings = {role: [] for role in ports.values()}
                    windows=fronts["batch_windows"]
                    for port,role in ports.items():
                        per_wave={"operation":1,"tactic":3,"shared":4}[role]
                        calls=sorted((start,duration) for p,start,duration in services
                                     if p==port and start>=windows[0][0]-2_000_000)
                        assert len(calls)==per_wave*len(windows),(role,len(calls))
                        for index,(start,duration) in enumerate(calls):
                            begin,end=windows[index//per_wave]
                            assert begin-2_000_000 <= start and start+duration <= end+2_000_000
                            timings[role].append({"batch_to_rpc_ms": round(max(0,start-begin)/1e6,3),
                                                  "model_rpc_ms": round(duration/1e6,3)})
                    fronts["timings"] = timings
                (evidence / "fronts.json").write_text(json.dumps(fronts, indent=2), encoding="utf-8")
                print("Fronts", json.dumps(fronts["roles"]), flush=True)
                missed_front_deadlines = sum(role["deadline_misses"] for role in fronts["roles"].values())
            send("bye", session=token)
            deadline = time.monotonic()+12
            while time.monotonic()<deadline:
                log = (evidence / "host.log").read_text(encoding="utf-8")
                if "tactic stopped" in log and (args.model_mode=="compact" or "operation stopped" in log):
                    break
                time.sleep(0.1)
            else:
                raise AssertionError("Every owned process must exit after the last active map")
            if args.model_mode=="compact":
                assert log.count("tactic ready model=Laya-Q8_0.gguf")==1 and "operation ready model=" not in log and "operation stopped" not in log
            result = dict(device=args.device, model_mode=args.model_mode, cold_ready_s=round(cold, 3), roles=results)
            for key,path in (("host_sha256",args.host),("mod_sha256",args.mod_zip),("runtime_sha256",args.server)):
                if path:
                    with path.open("rb") as source:
                        result[key]=hashlib.file_digest(source,"sha256").hexdigest()
            (evidence / "result.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
            print(evidence, json.dumps(result))
            if missed_front_deadlines:
                raise RuntimeError(f"{missed_front_deadlines} front decisions missed their deadline. Evidence: {evidence}")
        finally:
            host.terminate()
            host.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, type=Path)
    parser.add_argument("--server", required=True, type=Path)
    parser.add_argument("--weights", required=True, type=Path)
    parser.add_argument("--device", default="Vulkan0")
    parser.add_argument("--model-mode", choices=("compact","dual"), default="dual")
    parser.add_argument("--load", action="store_true", help="run 1/8/32-request deadline and choice measurements")
    parser.add_argument("--purpose-menus", action="store_true", help="score actual mirrored industry menus and protected controls over UDP; needs lupa.lua52")
    parser.add_argument("--mod-zip", type=Path, help="use the shipped Lua modules in the group load test")
    parser.add_argument("--front-load", type=int, choices=range(1, 101), metavar="ROUNDS",
                        help="measure the mixed demand of three 60-unit fronts and their coordinator")
    parser.add_argument("--output", type=Path, default=Path("out/host-checks"))
    parser.add_argument("--http-timing", type=Path, help="QA HttpTiming.dll for timing the local model calls")
    run(parser.parse_args())
