"""Run two real System One workers together and measure warm loopback requests."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
from hashlib import sha256
from http.client import HTTPConnection
import json
import math
import re
from pathlib import Path
import socket
import statistics
import subprocess
import time
from uuid import uuid4


MODELS = {
    "tactic": ("Laya-Q8_0.gguf", "ac6a51fd7a7907bc9dd61e85f7e6b989f57a635e2232a8f0345f5c51ca6cb3ea"),
    "operation": ("d1-2B-Q4_K_M.gguf", "adca5789ad30ae6027e8e936749bb9f19673097492ab26fa1c5b69643ca50b4b"),
}
SCENES = {
    "tactic": (
        "The biter squad's mission is to destroy the radar. A car already passed. "
        "It moves away three times faster than the squad. There is no intercept point.",
        {"resume": "Resume the reachable radar objective.", "chase": "Continue chasing the faster departing car."},
    ),
    "operation": (
        "A biter squad must reach the known east radar. The north corridor is blocked "
        "by a lake. The south corridor reaches the radar across clear ground.",
        {"south": "Take the known open southern corridor.", "north": "Advance into the blocked northern corridor."},
    ),
}

# Deliberately include a dominated option. Production must mask infeasible actions.
MIRRORS = {
    "tactic": [
        ("The car is 40 tiles away and moving away. It is faster than all our units. "
         "The radar remains reachable. The current mission is to defend the radar approach.", "resume"),
        ("The car is heading directly into the squad's reach and will collide in one second. "
         "The mission calls for intercepting the car when a catch is imminent.", "intercept"),
    ],
    "operation": [
        ("The north corridor reaches the radar. The south corridor ends in water with no crossing.", "north"),
        ("The south corridor reaches the radar. The north corridor ends in water with no crossing.", "south"),
    ],
}
MIRROR_CHOICES = {
    "tactic": {"resume":"Resume the radar mission.", "intercept":"Intercept the car."},
    "operation": {"north":"Use the north corridor.", "south":"Use the south corridor."},
}


def digest(path):
    value = sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(2**20), b""):
            value.update(block)
    return value.hexdigest()


def device_evidence(lines, device):
    if device == "cpu":
        return {"gpu_offload_verified": False, "device_log": []}
    gpu = re.escape(device)
    device_lines = [line for line in lines if re.search(rf"using device {gpu}(?:\s|$)", line)]
    offload = [line for line in lines if re.search(r"offloaded [1-9]\d*/\d+ layers to GPU", line, re.I)]
    buffer = re.compile(rf"\b{gpu}\s+model buffer size\s*=\s*([\d.]+) MiB")
    allocations = [line for line in lines if (match := buffer.search(line)) and float(match.group(1)) > 0]
    if not device_lines or not offload or not allocations:
        raise ValueError(f"Could not confirm model layers and allocated model memory on {device}")
    return {"gpu_offload_verified": True, "device_log": [device_lines[-1], offload[-1], allocations[-1]]}


def http(port, path, data=None, timeout=10):
    payload = None if data is None else json.dumps(data).encode("utf-8")
    connection = HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        connection.request("GET" if data is None else "POST", path, payload, {"Content-Type": "application/json"})
        response = connection.getresponse()
        raw = response.read()
        if response.status != 200:
            raise ConnectionError(f"{path}: HTTP {response.status}: {raw[:800]!r}")
        return json.loads(raw)
    finally:
        connection.close()


@contextmanager
def worker(server, model, role, device, log_dir, context_tokens=512):
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    alias = f"fed-{role}-{uuid4().hex}"
    log_path = log_dir / f"{role}.log"
    command = [str(server), "--model", str(model), "--alias", alias, "--host", "127.0.0.1",
               "--port", str(port), "--ctx-size", str(context_tokens), "--parallel", "1", "--threads", "2", "-lv", "5"]
    if device == "cpu":
        command += ["--device", "none", "--gpu-layers", "0"]
    else:
        command += ["--device", device, "--gpu-layers", "99"]
    with log_path.open("wb") as output:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=output,
                                   stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            started = time.perf_counter()
            deadline = started + 180
            while time.perf_counter() < deadline:
                if process.poll() is not None:
                    raise RuntimeError(f"{role} exited ({process.returncode}), see {log_path}")
                try:
                    if http(port, "/health", timeout=1).get("status") == "ok":
                        ids = [item["id"] for item in http(port, "/v1/models")["data"]]
                        if alias in ids:
                            break
                except OSError:
                    pass
                time.sleep(0.15)
            else:
                raise TimeoutError(f"{role} readiness timed out, see {log_path}")
            yield port, round(time.perf_counter() - started, 3)
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def decide(port, role, reverse=False, scene=None):
    state, choices = SCENES[role] if scene is None else scene
    if reverse:
        choices = dict(reversed(list(choices.items())))
    request = {"state": state, "questions": {"next": {
        "type": "choice", "instructions": "Which option best advances the squad's mission?",
        "criteria": choices,
    }}}
    start = time.perf_counter()
    answer = http(port, "/v1/systemone", request, 45)["answers"]["next"]
    ms = (time.perf_counter() - start) * 1000
    choice = answer["choice"]
    if choice not in choices:
        raise ValueError(f"Invalid {role} choice: {choice}")
    return choice, ms


def run(args):
    if args.rounds < 1:
        raise ValueError("--rounds must be positive")
    run_dir = args.output.resolve() / uuid4().hex[:12]
    run_dir.mkdir(parents=True)
    print(f"Diagnostic directory: {run_dir}", flush=True)
    for filename, expected in MODELS.values():
        if digest(args.weights / filename) != expected:
            raise ValueError(f"GGUF digest mismatch: {filename}")
    results = {"device_requested": args.device, "rounds": args.rounds, "workers": {}}
    with ExitStack() as stack:
        workers = {}
        for role, (filename, fingerprint) in MODELS.items():
            port, startup = stack.enter_context(worker(args.server.resolve(), (args.weights / filename).resolve(),
                                                       role, args.device, run_dir))
            workers[role] = port
            results["workers"][role] = {"model": filename, "sha256": fingerprint, "startup_s": startup}
        with ThreadPoolExecutor(max_workers=2) as pool:
            for role, port in workers.items():
                decide(port, role)
            samples = {role: [] for role in workers}
            for index in range(args.rounds):
                pending = {role: pool.submit(decide, port, role, index % 2 == 1) for role, port in workers.items()}
                for role, future in pending.items():
                    samples[role].append(future.result())
        for role, port in workers.items():
            contrasts = []
            for state, expected in MIRRORS[role]:
                for reverse in (False, True):
                    choice, _ = decide(port, role, reverse, (state, MIRROR_CHOICES[role]))
                    contrasts.append({"expected": expected, "choice": choice, "reversed": reverse})
            results["workers"][role]["mirror_checks"] = contrasts
    for role, observations in samples.items():
        times = sorted(ms for _, ms in observations)
        lines = (run_dir / f"{role}.log").read_text(encoding="utf-8", errors="replace").splitlines()
        results["workers"][role].update(choices=[choice for choice, _ in observations],
                                        p50_ms=round(statistics.median(times), 2),
                                        p95_ms=round(times[math.ceil(0.95 * len(times)) - 1], 2),
                                        **device_evidence(lines, args.device))
    text = json.dumps(results, indent=2)
    (run_dir / "results.json").write_text(text, encoding="utf-8")
    print(text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", required=True, type=Path)
    parser.add_argument("--weights", type=Path, default=Path("out/model-cache"))
    parser.add_argument("--device", default="Vulkan0")
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--output", type=Path, default=Path("out/model-probes"))
    run(parser.parse_args())
