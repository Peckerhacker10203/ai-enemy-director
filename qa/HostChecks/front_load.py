"""Replay simultaneous group decisions from the release Lua, through the Windows host."""
from pathlib import Path
import sys
import time
import zipfile

from load_cases import distribution


def utc_ns():
    # Python 3.12 time.time_ns() on Windows can round to a system clock tick.
    # The .NET HTTP listener emits precise UTC timestamps on the same machine.
    if sys.platform == "win32":
        import ctypes
        ticks = ctypes.c_ulonglong()
        ctypes.windll.kernel32.GetSystemTimePreciseAsFileTime(ctypes.byref(ticks))
        return (ticks.value - 116444736000000000) * 100
    return time.time_ns()


def run_fronts(send, read, session, rounds, mod_zip=None):
    root = Path(__file__).resolve().parents[2]
    sys.path.insert(0, str(root / "out/lua-python"))
    from lupa.lua52 import LuaRuntime

    lua = LuaRuntime()
    if mod_zip:
        # Pin all imported game modules to the very archive supplied for play.
        preload = lua.eval('function(name,source) package.preload[name]=assert(load(source,"@"..name)) end')
        with zipfile.ZipFile(mod_zip) as archive:
            for name in archive.namelist():
                relative = name.split("/",1)[-1]
                if "/" in relative and relative.endswith(".lua"):
                    preload(relative[:-4].replace("/", "."), archive.read(name).decode("utf-8"))
    lua.globals().probe_front_size = 60
    rows = lua.execute((root / "qa/lua/field_prompt_cases.lua").read_text(encoding="utf-8"))
    cases = {scene: [v for v in rows.values() if v["scene"] == scene] for scene in ("gap", "rendezvous")}
    received = {"tactic": [], "operation": []}
    missing = []
    batch_windows = []
    for wave in range(rounds):
        pending = {}
        sent_ns = utc_ns()
        tick = 1000 + 180 * wave
        for index, scene in enumerate(("gap", "gap", "gap", "rendezvous")):
            case = cases[scene][(wave + index) % len(cases[scene])]
            options = [dict(id=o["id"], label=o["label"]) for o in case["options"].values()]
            request = f"wave:{wave}:{index}"
            start = time.perf_counter()
            group = "rally" if index == 3 else str(index + 1)
            send("observe", session=session, role=case["role"], group=group, generation=wave+1,
                 tick=tick, expires=tick+case["ttl"], request=request, state=case["state"], options=options)
            pending[request] = (case, group, start)
        deadline = time.monotonic() + max(v[0]["ttl"] for v in pending.values())/60 + 0.2
        while pending and time.monotonic() < deadline:
            answer = read(deadline)
            if not answer or answer.get("request") not in pending:
                continue
            case, group, start = pending.pop(answer["request"])
            elapsed = 1000 * (time.perf_counter()-start)
            assert (answer["session"], answer["kind"], answer["group"], answer["generation"],
                    answer["role"]) == (session, "choice", group, wave+1, case["role"])
            assert answer["option"] in [o["id"] for o in case["options"].values()]
            received[case["role"]].append(dict(latency_ms=round(elapsed, 3), on_time=elapsed <= case["ttl"]*1000/60,
                                                correct=answer["option"] == case["expected"], variant=case["variant"],
                                                choice=answer["option"], expected=case["expected"]))
        missing.extend(pending)
        batch_windows.append([sent_ns, utc_ns()])
    return dict(fronts=3, paid_per_front=60, simultaneous_group_requests=4, rounds=rounds,
                distinct_situations={k: len(v) for k, v in cases.items()},
                roles={k: distribution(rounds*(3 if k == "tactic" else 1), v) for k, v in received.items()},
                replies=received, missing=missing, batch_windows=batch_windows)
