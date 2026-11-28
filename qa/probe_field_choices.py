"""Paired field decisions on two real local GGUFs. Start only private loopback workers."""
import argparse
from contextlib import ExitStack
import json
import math
from pathlib import Path
from statistics import median
from time import perf_counter
from uuid import uuid4

from probe_models import MODELS, device_evidence, digest, http, worker


# Each scene flips a single relevant situation or priority. Both candidate
# actions remain feasible. References are design expectations, not game labels.
CASES = {
    "tactic": [
        ("wounded", {"continue-trip": "Continue to destination.", "return-home": "Preserve the surviving group and return home."},
         ("Three of four animals are wounded. A turret still blocks the trip. The group's priority is survival.", "return-home"),
         ("Three of four animals are healthy. No shots on the last stretch. The group's priority is finishing delivery.", "continue-trip")),
        ("worm", {"worm_counter": "Counter after the stationary worm hit the pursuer.", "worm_guard": "Hold the guard by the worm."},
         ("The worm hit the pursuer. The driver is still approaching the nest and nearly destroyed. Repel the driver.", "worm_counter"),
         ("The worm hit the pursuer. A second driver remains outside the nest. The guard must keep the worm protected.", "worm_guard")),
        ("gap", {"exploit_gap": "Advance through the verified opening.", "gap_watch": "Hold the reserve at the gap."},
         ("The gap is open. The group behind the wall is ready and requests reinforcements immediately.", "exploit_gap"),
         ("The gap is open. The other group is still assembling. The orders require both groups to enter together.", "gap_watch")),
        ("supply-arm", {"supply_arm": "Attack the inserter seen carrying a magazine to its turret.", "attack": "Continue attacking the turret."},
         ("A turret is intact and rapidly repaired. The feeding inserter is undefended. The objective is to interrupt ammunition delivery.", "supply_arm"),
         ("A turret is heavily damaged and can be destroyed by the next hit. The feeding inserter is undefended. The objective is to silence the turret immediately.", "attack")),
    ],
    "operation": [
        ("scout", {"scout": "Send one scout to explore and return.", "wait": "Hold units at nests."},
         ("Two surplus animals are available. A nearby pollution plume is rising. The nest needs better local information.", "scout"),
         ("Two surplus animals are available. A nearby pollution plume is stable. The nest needs both animals available for an imminent defense.", "wait")),
        ("daughter", {"supply": "Send the available group to supply the daughter nest.", "raid": "Send the available group to the reported drill."},
         ("The daughter nest awaits its first delivery. The drill is idle. Establish the daughter's ability to send sorties.", "supply"),
         ("The daughter nest has received one delivery and can send sorties. The exposed drill is active. Stop its production now.", "raid")),
        ("route", {"probe": "Test the observed south approach with one scout.", "lead": "Advance to the last reported mining drill."},
         ("The direct route cost two entire squads. The south approach is known but untested. Learn whether the route explains the losses.", "probe"),
         ("The direct route was just confirmed open by a returning scout. Production has resumed. The operation must disable the mine before the next train.", "lead")),
        ("rendezvous", {"advance": "Begin the coordinated advance.", "recall": "Recall the groups."},
         ("Both groups reached their meeting points. The target is still exposed. Complete the planned joint attack.", "advance"),
         ("Both groups reached their meeting points. A new turret line was observed. The groups must preserve their remaining units.", "recall")),
    ],
}

# Alternative labels are fixed BEFORE running the comparison; each pair uses
# the exact same state and response IDs in A and B, including the held-out pair.
CONDITIONAL = {
    "wounded": ({"continue-trip": "Deliver with a mostly healthy group.",
                 "return-home": "Retreat with a mostly wounded group."},
                ("Only one of five carriers remains fit; four limp under fire. A delivery is still possible but losing the survivors would be costly.", "return-home"),
                ("Four of five carriers are fit; one limps. The site is close and the way ahead appears quiet.", "continue-trip")),
    "gap": ({"exploit_gap": "Send the reserve through when the front is ready for support.",
             "gap_watch": "Wait here while the front is still assembling."},
            ("A passage through the wall is clear. Only one of the four front animals has reached the meeting point. They need time to form up.", "gap_watch"),
            ("The wall has an opening. All four front animals reached the marked point. They are engaging the defenders.", "exploit_gap")),
    "rendezvous": ({"advance": "Commit both groups to an exposed objective.",
                    "recall": "Withdraw both groups from heavy defenses."},
                   ("At the rendezvous all squads report ready. Three turrets have just opened fire. The groups are outmatched.", "recall"),
                   ("At the rendezvous all squads report ready. The guards just left the target. No turret fire was observed.", "advance")),
}


def choose(port, state, choices, instructions="Which available option best advances the squad's current mission?"):
    body = {"state": state, "questions": {"next": {"type": "choice",
            "instructions": instructions,
            "criteria": dict(choices)}}}
    start = perf_counter()
    option = http(port, "/v1/systemone", body, 30)["answers"]["next"]["choice"]
    elapsed = round((perf_counter() - start) * 1000, 2)
    if option not in body["questions"]["next"]["criteria"]:
        raise ValueError(f"Unrecognized action {option!r}")
    return option, elapsed


def synthetic_inputs(compare):
    for role, cases in CASES.items():
        for name, baseline, *variants in cases:
            if compare and name not in CONDITIONAL:
                continue
            forms = [("baseline", baseline)]
            if compare:
                candidate, *extra = CONDITIONAL[name]
                variants.extend(extra)
                forms.append(("conditional", candidate))
            for number, (state, expected) in enumerate(variants, 1):
                yield role, name, number, state, expected, forms, number > 2


def production_inputs():
    from lupa.lua52 import LuaRuntime
    packets = LuaRuntime().execute((Path(__file__).parent / "lua" / "field_prompt_cases.lua").read_text(encoding="utf8"))
    for index in range(1, len(packets) + 1):
        packet = packets[index]
        labels = {o["id"]: o["label"] for o in packet["options"].values()}
        yield (packet["role"], packet["scene"], packet["variant"], packet["state"],
               packet["expected"], [("production", labels)], True)


def purpose_inputs(holdout=False, mod_zip=None):
    from lua.test_replicas import LuaRuntime, plain, json_value
    scene = (Path(__file__).parent / "lua/purpose_menus.lua").read_text(encoding="utf8")
    cases = ("none", "power", "ammo")
    if holdout:
        cases += ("idle-changed", "scout", "reserve", "both-guarded")
    for guarded in cases:
        for variant, mirror in enumerate((False, True), 1):
            lua = LuaRuntime(unpack_returned_tuples=True)
            lua.execute("package.path='mod/?.lua;'..package.path;script={active_mods={base='2.1.25'}}")
            if mod_zip:
                import zipfile
                preload = lua.eval('function(name,source) package.preload[name]=assert(load(source,"@"..name)) end')
                with zipfile.ZipFile(mod_zip) as archive:
                    for entry in archive.namelist():
                        path = entry.partition("/")[2]
                        if "/" in path and path.endswith(".lua"):
                            preload(path[:-4].replace("/", "."), archive.read(entry).decode("utf8"))
            packets = []
            lua.globals().capture = lambda p: packets.append(json_value(plain(p)))
            lua.globals().encode = lambda p: json.dumps(json_value(plain(p)), separators=(",", ":"))
            lua.globals().mirror, lua.globals().defended = mirror, guarded
            lua.globals().holdout = holdout
            expected = lua.execute(scene)
            packet = next(p for p in reversed(packets) if p["role"]=="operation")
            labels = {o["id"]:o["label"] for o in packet["options"]}
            assert expected in labels
            # Both Compact (Laya) and Dual (Liquid) actually receive colony
            # operations. Give each worker the same operation question.
            for role in MODELS:
                yield role, "guarded-"+guarded, variant, packet["state"], expected, [("purpose", labels)], holdout


def run(root, output, compare, production, purpose=False):
    active = json.loads((root / "active.json").read_text(encoding="utf-8-sig"))["Current"]
    bundle = root / active["Directory"]
    receipt = json.loads((bundle / "receipt.json").read_text(encoding="utf-8-sig"))
    runtime = bundle / "runtime" / "llama-server.exe"
    hashes = {f["Name"].replace("\\", "/"): f["Sha256"] for f in receipt["Files"]}
    server_hash = digest(runtime)
    if server_hash != hashes["runtime/llama-server.exe"]:
        raise ValueError("Unexpected llama-server executable")
    dest = output / uuid4().hex[:12]
    dest.mkdir(parents=True)
    rows = []
    result = {"bundle": bundle.name, "device": active["Device"], "server_sha256": server_hash, "compare_prompts": compare,
              "production_holdout": production, "purpose_menus": purpose,
              "protocol": "/v1/systemone", "workers": {}, "samples": rows}
    print(f"Probes in {dest}", flush=True)
    with ExitStack() as stack:
        ports = {}
        for role, (filename, expected) in MODELS.items():
            model = bundle / "weights" / filename
            if digest(model) != expected:
                raise ValueError(f"Unexpected GGUF for {role}")
            port, cold = stack.enter_context(worker(runtime.resolve(), model.resolve(), role, active["Device"], dest,
                                                   context_tokens=1024 if purpose else 512))
            ports[role] = port
            result["workers"][role] = {"gguf": filename, "sha256": expected, "ready_s": cold}
        for role, port in ports.items():
            choose(port, "Ready. Hold the existing order.", [("hold", "Hold the existing order.")])
        inputs = purpose_inputs() if purpose else production_inputs() if production else synthetic_inputs(compare)
        for role, name, number, state, expected, forms, held_out in inputs:
            for reversed_order in (False, True):
                for form, choices in (reversed(forms) if reversed_order else forms):
                    options = sorted(choices.items(), reverse=reversed_order)
                    if purpose:
                        raids = [label for key, label in options if key.startswith("raid:")]
                        assert "Prefer exposed targets. At similar risk," in state and len(raids) >= 2
                        assert any("Low-risk attack." in label for label in raids)
                        chosen, elapsed = choose(ports[role], state, options,
                            "What is the safest way to damage the most important visible industry?")
                    else:
                        chosen, elapsed = choose(ports[role], state, options)
                    rows.append(dict(role=role, scene=name, variant=number, form=form, held_out=held_out,
                                     order=[k for k, _ in options], state=state, labels=choices,
                                     expected=expected, choice=chosen, correct=chosen == expected, latency_ms=elapsed))
    for role, info in result["workers"].items():
        rows_for_role = [row for row in rows if row["role"] == role]
        times = sorted(row["latency_ms"] for row in rows_for_role)
        info.update(device_evidence((dest / f"{role}.log").read_text(encoding="utf8", errors="replace").splitlines(), active["Device"]))
        info.update(correct=sum(row["correct"] for row in rows_for_role), total=len(times),
                    median_ms=round(median(times), 2), p95_ms=times[math.ceil(.95*len(times))-1])
    (dest / "results.json").write_text(json.dumps(result, indent=2), encoding="utf8")
    for role, info in result["workers"].items():
        for form in sorted({r["form"] for r in rows if r["role"] == role}):
            trials = [r for r in rows if r["role"] == role and r["form"] == form]
            print(role, form, sum(r["correct"] for r in trials), "/", len(trials))
        print(role, "median_ms", info["median_ms"], "p95_ms", info["p95_ms"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("out/Spieltest/Host"))
    parser.add_argument("--output", type=Path, default=Path("out/field-model-checks"))
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--compare-prompts", action="store_true", help="run fixed-label A/B on original and held-out field situations")
    modes.add_argument("--production-holdout", action="store_true", help="capture actual Lua requests for twelve new cases; needs bundled lupa.lua52")
    modes.add_argument("--purpose-menus", action="store_true", help="replay actual power/ammunition operation menus on Compact and Dual workers; needs lupa.lua52")
    args = parser.parse_args()
    run(args.root.resolve(), args.output.resolve(), args.compare_prompts, args.production_holdout, args.purpose_menus)
