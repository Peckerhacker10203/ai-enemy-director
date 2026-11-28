"""Exercise a private copy of an existing world with the shipping Windows host and both local models."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import re
import shutil
import secrets
import socket
import subprocess
import time
from zipfile import ZipFile

from engine_model_run import runtime_settings, stage
from HostChecks.runtime_fixture import app_command, seed_runtime_fixture
from live_model_game import ROOT, game, write_json
from megabase_save import sha


def timings(log):
    by_role=defaultdict(list)
    for role,ms in re.findall(r"choice role=(operation|tactic|plan) latency_ms=([0-9]+)",log):
        by_role[role].append(int(ms))
    results={}
    for role,samples in by_role.items():
        samples.sort()
        results[role]=dict(count=len(samples),p50_ms=samples[math.ceil(len(samples)*.50)-1],
            p95_ms=samples[math.ceil(len(samples)*.95)-1],max_ms=samples[-1])
    return results


def stage_mass_fixture(scene, archive_name):
    mods = scene.parent
    archived = (mods / archive_name).rename(mods.parents[1] / archive_name)
    with ZipFile(archived) as package:
        package.extractall(mods)
    product = mods / archived.stem
    observer = ROOT / "qa/megabase-mass.lua"
    hook = ROOT / "qa/megabase-mass-product.lua"
    shutil.copyfile(observer, scene / "megabase-mass.lua")
    shutil.copyfile(hook, product / "qa-megabase-mass.lua")
    with (product / "control.lua").open("a", encoding="utf-8") as control:
        control.write("\nrequire('qa-megabase-mass')\n")
    return {observer.name: sha(observer), hook.name: sha(hook),
            "instrumented_control_sha256": sha(product / "control.lua")}


def paid_peak(mass):
    peak = mass.get("peak_formation") or {}
    groups = peak.get("groups") or []
    paid = [member for g in groups for member in g["members"]]
    if ((groups and not isinstance(peak.get("tick"), int)) or len({g["id"] for g in groups}) != len(groups)
            or len(set(paid)) != len(paid) or mass["peak_simultaneous_animals"] != len(paid)):
        raise ValueError("Reported peak is not supported by unique same-tick groups and paid animal IDs")
    return groups


def full_formation(mass, fronts):
    groups=paid_peak(mass)
    return len(groups)==fronts and all(len(g["members"])==60 for g in groups)


def full_strength_choices(mass, history, fronts):
    offered = defaultdict(set)
    for option in mass.get("offers", []):
        if option["fronts"] == fronts and option["animals"] == 60 * fronts:
            offered[option["request"]].add(option["id"])
    result = []
    for row in history:
        if row.get("event") != "choice" or row.get("group") != "front":
            continue
        ids = sorted(offered[row["order"]].intersection(row["options"]))
        if ids:
            result.append(dict(request=row["order"], tick=row["tick"], full_strength_options=ids,
                               chosen=row["chosen"], chose_full_strength=row["chosen"] in ids))
    return result


def evaluate_mass(report, mode, fronts, observe_only):
    mass=report.get("mass") or {}
    sites=mass.get("sites") or []
    if (mass.get("mode") != mode or len(sites) != fronts or len({s["target_id"] for s in sites}) != fronts
            or any(s["target_initial_hp"] <= 0 or s["target_initial_energy"] <= 0 or s["animals_added"] < 60
                   or s.get("legal_capacity") != 60 or (mode=="controlled" and s.get("booked") != 60) for s in sites)):
        raise RuntimeError("Missing separately stocked fronts at living, powered original defenses")
    full=full_formation(mass,fronts)
    report["full_formation_measured"]=report["formation_goal_met"]=full
    shortfall="Expected a single tick with distinct groups of 60 unique living paid animals"
    if not full:
        report["formation_shortfall"]=shortfall
    if mode=="free":
        report["full_strength_choices"]=full_strength_choices(mass,report["operation_history"],fronts)
        if not report["host_timing"].get("operation"):
            raise RuntimeError("No real Liquid inference measured during the free scenario")
        answered=bool(report["full_strength_choices"])
        report["full_strength_menu_answered"]=answered
        report["full_strength_selected"]=any(c["chose_full_strength"] for c in report["full_strength_choices"])
        report["strict_criterion"]="full_strength_menu_answered"
        report["strict_criterion_met"]=answered
        if not answered and not observe_only:
            raise RuntimeError("No consumed Liquid decision on a menu containing the full-strength paid option")
    else:
        report["strict_criterion"]="full_formation_measured"
        report["strict_criterion_met"]=full
        if not full and not observe_only:
            raise RuntimeError(shortfall)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("factorio","package","host","installation","save","output"):
        parser.add_argument("--"+flag, type=Path, required=True)
    parser.add_argument("--ticks", type=int, default=3600)
    parser.add_argument("--difficulty",choices=("easy","medium","hard","nightmare"))
    modes=parser.add_mutually_exclusive_group()
    modes.add_argument("--turret-contact",action="store_true",help="Place one autonomous group by an existing powered turret")
    modes.add_argument("--encounter", action="store_true", help="Add one nest and up to 48 animals near existing industry on the copy")
    modes.add_argument("--mass", choices=("free", "controlled"),
        help="Stock exterior nests by original defenses. Free uses Liquid's choices; controlled books paid raids directly.")
    parser.add_argument("--fronts", type=int, choices=(1, 3), help="Mass scenario front count (default 3)")
    parser.add_argument("--rear-rally",action="store_true",
        help="Controlled scenario only: order paid groups to an exterior rally point while later cohorts assemble")
    parser.add_argument("--observe-only",action="store_true",
        help="Keep incomplete mass formations or missing full-strength menus as measured outcomes. Stock and original defenses must still verify.")
    parser.add_argument("--ranged",action="store_true",help="Use spitters in the turret-contact scene")
    args=parser.parse_args()
    if args.ranged and not args.turret_contact:
        parser.error("--ranged requires --turret-contact")
    if args.fronts and not args.mass:
        parser.error("--fronts requires --mass")
    if args.rear_rally and args.mass != "controlled":
        parser.error("--rear-rally requires --mass controlled")
    if args.mass and args.difficulty not in (None, "nightmare"):
        parser.error("Mass scenarios require the Nightmare recruitment limits")
    args.difficulty = args.difficulty or ("nightmare" if args.mass else "medium")
    fronts = args.fronts or 3
    out=args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    if args.ticks < 120 or args.ticks > 36000:
        parser.error("Choose 120 to 36000 ticks")
    cfg=stage(out,args.package.resolve(),args.factorio.resolve(),normal_damage=True)
    settings={"fed-host-port":cfg["host_port"],"fed-game-port":cfg["game_port"],"fed-brain-profile":"off",
        "fed-reference-mode":False,"fed-difficulty":args.difficulty}
    if args.mass:
        settings.update({"fed-wave-fronts": fronts, "fed-wave-active": 60 * fronts, "fed-wave-size": 60})
    (out/"world/mods/mod-settings.dat").write_bytes(runtime_settings(cfg["game_version"],settings))
    cfg.update(settings=settings, supplied_world=True)
    cfg.pop("map_seed",None)
    scene=out/"world/mods/engine-model-scene_1.0.0"
    shutil.copyfile(ROOT/"qa/megabase-observer.lua",scene/"control.lua")
    extra = ""
    if args.mass:
        cfg.update(mass=args.mass, fronts=fronts, rear_rally=args.rear_rally, qa_fixture=stage_mass_fixture(scene, cfg["archive"]))
        extra = f",mass='{args.mass}',fronts={fronts},rear_rally={str(args.rear_rally).lower()}"
    (scene/"qa-config.lua").write_text("return {encounter="+str(args.encounter).lower()+",contact="+str(args.turret_contact).lower()+",ranged="+str(args.ranged).lower()+extra+"}\n",encoding="ascii")
    write_json(out/"run.json",cfg)
    snapshot=out/"world/saves/input.zip"
    shutil.copyfile(args.save,snapshot)
    slot=json.loads((args.installation/"active.json").read_bytes())["Current"]
    host=args.host.resolve()
    seed_runtime_fixture(host,out/"host-data")
    with socket.socket() as sock:
        sock.bind(("127.0.0.1",0))
        rcon_port=sock.getsockname()[1]
    password=secrets.token_hex(24)
    key=out/"temporary-rcon.key"
    command=[*app_command(host),"--assets",str((args.installation/slot["Directory"]).resolve()),
        "--data",str(out/"host-data"),"--device",slot["Device"],"--port",str(cfg["host_port"])]
    report=dict(save_sha256=sha(snapshot),mod_sha256=cfg["archive_sha256"],engine=cfg["game_version"],
        host_sha256=sha(host),encounter=args.encounter,model_mode="dual",requested_ticks=args.ticks)
    if args.mass:
        report.update(mass_mode=args.mass, requested_fronts=fronts, qa_fixture=cfg["qa_fixture"],
                      operation_history=[])
    recorded=set()
    try:
        if cfg["console_reply"]:
            key.write_text(password,encoding="ascii")
            command.extend(["--legacy-rcon-port",str(rcon_port),"--legacy-rcon-password-file",str(key)])
        with (out/"host-console.log").open("wb") as logs:
            proc=subprocess.Popen(command,stdout=logs,stderr=subprocess.STDOUT,stdin=subprocess.DEVNULL,
                creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
            try:
                with game(out,cfg["command"],0,cfg["game_port"],report,rcon_port=rcon_port,password=password,
                          supplied_save=snapshot) as server:
                    start=time.monotonic()
                    while time.monotonic()-start < 240+args.ticks/12:
                        if server.poll() is not None or proc.poll() is not None:
                            raise RuntimeError("A private test process stopped before the requested tick")
                        try:
                            frame=json.loads((out/"world/script-output/megabase-live.json").read_bytes())
                        except (OSError,ValueError):
                            time.sleep(.2)
                            continue
                        if args.mass:
                            for row in frame.get("trace", []):
                                if row.get("role") != "operation" and row.get("event") != "departure":
                                    continue
                                identity=(row["event"], row.get("order"), row.get("group"), row["tick"])
                                if identity not in recorded:
                                    recorded.add(identity)
                                    report["operation_history"].append(row)
                            report.update(frame)
                        if frame["ticks"] >= args.ticks:
                            report.update(frame)
                            break
                        time.sleep(.4)
                    else:
                        raise TimeoutError("No completed observation window")
            finally:
                proc.terminate()
                proc.wait(timeout=20)
        host_log=(out/"host-console.log").read_text(errors="replace")
        report["gpu_roles"]=sorted(set(re.findall(r"(tactic|operation) ready model=[^\n]+?gpu_offload_verified=True",host_log)))
        report["host_timing"]=timings(host_log)
        report["models"]={role:dict(filename=name, sha256=digest, device=device) for role,name,digest,device in
            re.findall(r"(tactic|operation) ready model=(\S+) sha256=([0-9a-f]{64}) device=(\S+) gpu_offload_verified=True",host_log)}
        if report.get("game_exit") != 0 or report["status"] != "ready" or report["gpu_roles"] != ["operation","tactic"]:
            raise RuntimeError("Engine shutdown, ready status or dual GPU offload missing")
        raid=(report.get("encounter") or {}).get("raid") if args.encounter else None
        tactic=bool(report.get("tactical_choice") and report["turret_reaction"]["applied"]>0)
        report["encounter_raid_measured"]=bool(raid)
        report["contact_choice_measured"]=tactic
        if args.encounter and not args.observe_only and not raid:
            raise RuntimeError("No measured paid raid from the added nest or to its nearby original machine")
        if args.turret_contact and not args.observe_only and not tactic:
            raise RuntimeError("No accepted tactical choice for the autonomous test group")
        if args.mass:
            game_log=(out/"game.log").read_text(errors="replace")
            report["loaded_mods"]=sorted(re.findall(r"(?m)^\s*[\d.]+ Checksum of ([^:\n]+): \d+\s*$",game_log))
            if report["loaded_mods"] != ["base","engine-model-scene","factorio-enemy-director"]:
                raise RuntimeError("Unexpected mods loaded in the standalone endgame test")
            report["original_save_verified"] = sha(args.save) == report["save_sha256"]
            if not report["original_save_verified"]:
                raise RuntimeError("Supplied save changed during the run")
            evaluate_mass(report,args.mass,fronts,args.observe_only)
        report["result"]="passed"
    except Exception as exc:
        report.update(result="failed",error=str(exc))
        raise
    finally:
        key.unlink(missing_ok=True)
        write_json(out/"result.json",report)
        print(json.dumps({k:report[k] for k in ("engine","ticks","status","result","error","host_timing",
            "encounter_raid_measured","contact_choice_measured") if k in report},indent=2),flush=True)


if __name__=="__main__":
    main()
