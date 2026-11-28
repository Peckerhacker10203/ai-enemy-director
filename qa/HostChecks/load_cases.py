"""Bounded loopback bursts. Each request has two legal actions and a stated mission."""

import math
import statistics
import time


def scenario(role, index, series):
    if role == "operation":
        preferred = "north" if index % 2 == 0 else "south"
        options = {"north": "Use the reachable northern corridor.", "south": "Use the reachable southern corridor."}
        state = (f"Sector {series}-{index}. Both routes reach the radar. The mission is to minimize losses. "
                 f"The {preferred} route is clear. The other route passes three observed gun turrets.")
    else:
        preferred = "radar" if index % 2 == 0 else "car"
        options = {"radar": "Attack the visible radar.", "car": "Intercept the stationary car."}
        state = (f"Squad {series}-{index}. The stationary car and radar are both visible, in range and undefended. "
                 f"The orders specifically name the {preferred} as the priority target.")
    return state, options, preferred


def distribution(total, received):
    times = sorted(r["latency_ms"] for r in received)
    return dict(requested=total, received=len(times),
                on_time=sum(r["on_time"] for r in received),
                deadline_misses=total-sum(r["on_time"] for r in received),
                missing=total-len(times), mission_match=sum(r["correct"] for r in received),
                p50_ms=round(statistics.median(times), 1) if times else None,
                p95_ms=round(times[math.ceil(.95*len(times))-1], 1) if times else None)


def run_bursts(send, read, session):
    batches = []
    tick = 1000
    for lane in ("tactic", "operation", "mixed"):
        for count in (1, 8, 32):
            for phase in ("novel", "repeated-reversed"):
                tick += 400
                pending, replies = {}, []
                started = time.monotonic()
                for i in range(count):
                    role = ("operation" if i % 4 == 3 else "tactic") if lane == "mixed" else lane
                    state, options, preferred = scenario(role, i, f"{lane}-{count}")
                    candidates = list(options.items())
                    if phase == "repeated-reversed":
                        candidates.reverse()
                    group = f"g{i}"
                    request = f"load:{tick}:{i}"
                    ttl = 75 if role == "tactic" else 180
                    send("observe", session=session, role=role, group=group, generation=tick, request=request,
                         tick=tick, expires=tick+ttl, state=state,
                         options=[dict(id=k, label=v) for k, v in candidates])
                    pending[request] = dict(start=time.monotonic(), role=role, allowed=options, expected=preferred,
                                            group=group, ttl=ttl)
                last = started + max(p["ttl"] for p in pending.values()) / 60 + .18
                while pending and time.monotonic() < last:
                    packet = read(last)
                    if packet is None:
                        continue
                    assert packet["session"] == session and packet["kind"] == "choice"
                    if packet["request"] not in pending:
                        continue  # A packet from a previous burst can only count in that burst.
                    job = pending.pop(packet["request"])
                    assert (packet["generation"] == tick and packet["group"] == job["group"] and
                            packet["role"] == job["role"] and packet["option"] in job["allowed"])
                    latency = (time.monotonic()-job["start"])*1000
                    replies.append(dict(group=job["group"], role=job["role"], choice=packet["option"],
                                        expected=job["expected"], correct=packet["option"] == job["expected"],
                                        latency_ms=round(latency, 2), on_time=latency <= job["ttl"]*1000/60))
                stats = distribution(count, replies)
                print(lane, count, phase, stats, flush=True)
                batches.append(dict(lane=lane, groups=count, phase=phase, stats=stats, replies=replies,
                                    missing_requests=list(pending)))
    # After an oversubscribed burst, issue the next legal order on a new generation.
    tick += 400
    send("observe", session=session, role="tactic", request="recovery", group="g0", generation=tick,
         tick=tick, expires=tick+75, state="Resume the stored radar objective.",
         options=[dict(id="resume", label="Resume the reachable radar objective.")])
    end = time.monotonic()+1.25
    while time.monotonic() < end:
        packet = read(end)
        if packet and packet.get("request") == "recovery":
            assert packet["option"] == "resume" and packet["generation"] == tick
            return dict(batches=batches, recovered=True)
    raise AssertionError("Lost the first fresh tactical order after the load bursts")
