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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("factorio","package","host","installation","save","output"):
        parser.add_argument("--"+flag, type=Path, required=True)
    parser.add_argument("--ticks", type=int, default=3600)
    parser.add_argument("--difficulty",choices=("easy","medium","hard","nightmare"))
    modes=parser.add_mutually_exclusive_group()
    modes.add_argument("--turret-contact",action="store_true",help="Place one autonomous group by an existing powered turret")
    modes.add_argument("--encounter", action="store_true", help="Add one nest and up to 48 animals near existing industry on the copy")
    parser.add_argument("--observe-only",action="store_true",
        help="Keep a missing encounter raid or contact choice as a measured outcome.")
    parser.add_argument("--ranged",action="store_true",help="Use spitters in the turret-contact scene")
    args=parser.parse_args()
    if args.ranged and not args.turret_contact:
        parser.error("--ranged requires --turret-contact")
    args.difficulty = args.difficulty or "medium"
    out=args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    if args.ticks < 120 or args.ticks > 36000:
        parser.error("Choose 120 to 36000 ticks")
    cfg=stage(out,args.package.resolve(),args.factorio.resolve(),normal_damage=True)
    settings={"fed-host-port":cfg["host_port"],"fed-game-port":cfg["game_port"],"fed-brain-profile":"off",
        "fed-reference-mode":False,"fed-difficulty":args.difficulty}
    (out/"world/mods/mod-settings.dat").write_bytes(runtime_settings(cfg["game_version"],settings))
    cfg.update(settings=settings, supplied_world=True)
    cfg.pop("map_seed",None)
    scene=out/"world/mods/engine-model-scene_1.0.0"
    shutil.copyfile(ROOT/"qa/megabase-observer.lua",scene/"control.lua")
    (scene/"qa-config.lua").write_text("return {encounter="+str(args.encounter).lower()+",contact="+str(args.turret_contact).lower()+",ranged="+str(args.ranged).lower()+"}\n",encoding="ascii")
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
