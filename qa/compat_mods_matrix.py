"""Create and reload private Factorio 2.0.77 or 2.1.25 saves with the matching release.

Pass --package, --exe and --originals (the directory containing the six pinned mod ZIPs).
The original third-party ZIPs are user-supplied. Nothing is downloaded.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import zipfile

from engine_model_run import prop_dict, prop_string

ROOT = Path(__file__).resolve().parents[1]
saved_executable = ROOT/"out/Spieltest/game-path.txt"
GAME = Path(os.environ.get("FACTORIO_EXE") or
            (saved_executable.read_text(encoding="utf-8-sig").strip() if saved_executable.is_file() else
             shutil.which("factorio") or "factorio"))
DIRECTOR = "factorio-enemy-director"
FIXTURE = "director-compat-qa"
PICKS = ("RampantArsenalFork", "combat-mechanics-overhaul", "bobwarfare", "bobvehicleequipment", "alien-module")
PINS = {
    "RampantArsenalFork": ("1.1.1", "8dbc1ba5f5fa8a89938b506d836efc84e24a2027"),
    "combat-mechanics-overhaul": ("0.7.2", "d67637fef9882afd5e2119fca2cee9d515eda023"),
    "bobwarfare": ("2.1.0", "8c91d8258e1239b898d2ad95a81ca8c55911583b"),
    "bobvehicleequipment": ("2.1.1", "e112607d071ae4e5928705a1efaac3b158637928"),
    "alien-module": ("2.1.8", "d398d0937f26f368529e7ec39d3f371c0ab25469"),
    "boblibrary": ("2.1.0", "c2f97c52bb45fc26643a397899bd6e269622940e"),
}
BUILTIN = {"base","quality","space-age","elevated-rails"}
PATCHES = {"2.0": "2.0.77", "2.1": "2.1.25"}
SERIES_PINS = {"2.0": PINS, "2.1": {
    "RampantArsenalFork": ("1.2.0", "28ee2396bc93e47ef547ed86f71974a11cc3bde4"),
    "combat-mechanics-overhaul": ("0.8.0", "bb3d3908412576ebf6db4e4f970a36236ca95416"),
    "bobwarfare": ("3.0.3", "ea2ce5ef8bee4c7628c29e7b68b6807c554e16fa"),
    "bobvehicleequipment": ("3.0.1", "ff8f715345d53fb164ca15d2524496273bc1110c"),
    "alien-module": ("3.0.5", "bc4fecfbe98d52f1e2844d6ed6c60b3334f0673b"),
    "boblibrary": ("3.0.2", "e353a15639b27f24b6599bb223208e66cb63ebe3"),
}}


def digest(path, algorithm="sha256"):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, algorithm).hexdigest()


def read_manifest(package):
    with zipfile.ZipFile(package) as archive:
        return json.loads(archive.read(package.stem + "/info.json"))


def save_json(path, result):
    path.write_text(json.dumps(result, indent=2, ensure_ascii=False), encoding="utf8")


def link_file(source, target):
    if target.is_file() and digest(target) == digest(source):
        return
    if target.exists():
        target.unlink()
    try:
        os.link(source, target)
    except OSError:
        shutil.copyfile(source, target)


def setting_bytes(overrides, series="2.0"):
    def value(x):
        if isinstance(x,bool):
            return b'\1\0'+bytes([x])
        if isinstance(x,int):
            return b'\2\0'+struct.pack('<d',x)
        return b'\3\0'+prop_string(x)
    version=map(int,PATCHES[series].split("."))
    return struct.pack("<4H?",*version,0,False)+prop_dict({
        "startup":prop_dict({key:prop_dict({"value":value(x)}) for key,x in overrides.items()}),
        "runtime-global":prop_dict({}),"runtime-per-user":prop_dict({})})


def active_mods(profile,mask,series="2.0"):
    active={"base",DIRECTOR}
    if profile not in ("base","quality","space-age") or not 0<=mask<32:
        raise ValueError("expected base, quality or space-age and a mask between 0 and 31")
    active.update(name for i,name in enumerate(PICKS) if mask & 1<<i)
    if {"bobwarfare","bobvehicleequipment"} & active:
        active.add("boblibrary")
    if profile!="base":
        active.add("quality")
        if series=="2.1":
            active.add("recycler")
    if profile=="space-age":
        active.update(("space-age","elevated-rails"))
    return active


def engine(command, logfile, timeout=150):
    with logfile.open("w",encoding="utf8") as log:
        result=subprocess.run(command,stdout=log,stderr=subprocess.STDOUT,stdin=subprocess.DEVNULL,
            timeout=timeout,creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
    return result.returncode,logfile.read_text(encoding="utf8",errors="replace")


def stage(here, exe, archives, active, overrides, series):
    mods=here/"mods"
    world=here/"world"
    mods.mkdir(parents=True, exist_ok=True)
    world.mkdir(exist_ok=True)
    builtins=BUILTIN|{"recycler"} if series=="2.1" else BUILTIN
    for name in sorted((active - builtins) & set(archives)):
        link_file(archives[name],mods/archives[name].name)
    save_json(mods/"mod-list.json",{"mods":[dict(name=name,enabled=name in active)
        for name in sorted(builtins|set(archives)|active)]})
    (mods/"mod-settings.dat").write_bytes(setting_bytes(overrides,series))
    cfg=here/"config.ini"
    cfg.write_text(f"[path]\nread-data={exe.parents[2].as_posix()}/data\nwrite-data={world.as_posix()}\n"
                   "[other]\nenable-crash-log-uploading=false\n", encoding="utf8")
    return [exe,"--config",cfg,"--mod-directory",mods]


def originals(folder,series="2.0"):
    archives={}
    for name,(version,expected) in SERIES_PINS[series].items():
        source=folder/f"{name}_{version}.zip"
        if digest(source,"sha1")!=expected:
            raise ValueError(f"Unexpected {name} {version} archive")
        archives[name]=source
    return archives


def run_case(exe,archives,out,key,profile,mask,overrides,missing,*,series="2.0"):
    here=out/key
    receipt=here/"receipt.json"
    if receipt.exists():
        previous=json.loads(receipt.read_bytes())
        if previous.get("passed"):
            return previous
    active=active_mods(profile,mask,series)
    active.add(FIXTURE)
    if missing:
        active.discard(missing)
    result=dict(key=key,profile=profile,mask=mask,active=sorted(active),settings=overrides,expected_missing=missing)
    try:
        command=stage(here,exe,archives,active,overrides,series)
        mod=here/"mods"/(FIXTURE+"_1.0.0")
        mod.mkdir(exist_ok=True)
        save_json(mod/"info.json",dict(name=FIXTURE,version="1.0.0",title="Private compatibility probe",
            author="QA",factorio_version=series,dependencies=["base = "+PATCHES[series],DIRECTOR]))
        shutil.copyfile(Path(__file__).with_name("compat_mods_fixture.lua"),mod/"control.lua")
        save=here/"initial.zip"
        code,log=engine([*command,"--create",save,"--map-gen-seed","104729"],here/"create.log")
        result["create_exit"]=code
        if missing:
            if code==0 or "Missing required dependency "+missing not in log:
                raise RuntimeError("expected missing "+missing+" in create.log")
        else:
            seen=set(re.findall(r"Checksum of ([\w-]+):",log))
            if code or active!=seen or not save.is_file() or "Map version "+PATCHES[series] not in log:
                raise RuntimeError("unexpected mods or failed to create; see create.log")
            code,log=engine([*command,"--benchmark",save,"--benchmark-ticks","360","--benchmark-runs","1"],here/"reload.log")
            result["reload_exit"]=code
            rows=[json.loads(s.split("ED-MOD-MATRIX ",1)[1]) for s in log.splitlines() if "ED-MOD-MATRIX " in s]
            if code or len(rows)!=1 or rows[0]["tick"]<60:
                raise RuntimeError("runtime assertion failed; see reload.log")
            fact=rows[0]
            for setting,value in overrides.items():
                if fact["settings"].get(setting)!=value:
                    raise RuntimeError("startup option not applied: "+setting)
            if set(fact["active"])!=active.intersection(PICKS):
                raise RuntimeError("runtime active mismatch")
            result["observed"]=fact
        result["passed"]=True
    except (OSError,KeyError,AssertionError,ValueError,RuntimeError,subprocess.TimeoutExpired) as exc:
        result.update(passed=False,error=str(exc))
    save_json(receipt,result)
    return result


def cases():
    standard=[(f"{p}-{m:02}",p,m,{},None) for p in ("base","quality","space-age")
        for m in range(16 if p=="base" else 32)]
    options=[]
    for name in ("enableAmmoTypes","enableRifleTurret","enableEquipment","enableVehicle","enableNuclearGeneratorEquipmentConsuming","enableReinforcedPipes"):
        options.append((f"arsenal-{name}-off","base",1,{"rampant-arsenal-"+name:False},None))
    for spitter,worm in [(False,True),(True,False),(False,False)]:
        options.append((f"cmo-spit-{int(spitter)}-worm-{int(worm)}","base",2,{"spitter-spit-blockable":spitter,"worm-spit-blockable":worm},None))
    options.extend([
        ("cmo-200","base",2,{"unit-range":200},None),
        ("bob-grid-off","base",8,{"bobmods-vehicleequipment-enablevehiclegrids":False},None),
        ("alien-drop-low","quality",16,{"alien-module-drop-amount":50},None),
        ("alien-hyper-off","quality",16,{"alien-module-hyper-ammo-enabled":False,"alien-module-hyper-quality-enabled":False},None),
        ("missing-quality","base",16,{},"quality"),("warfare-no-library","base",4,{},"boblibrary"),
        ("vehicle-no-library","base",8,{},"boblibrary")])
    return standard+options


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package",type=Path,required=True)
    parser.add_argument("--exe",type=Path,default=GAME)
    parser.add_argument("--originals",type=Path,default=ROOT/"out/mod-research/originals")
    parser.add_argument("--output",type=Path,default=ROOT/"out/compat-mods")
    parser.add_argument("--workers",type=int,choices=range(1,9),default=3)
    parser.add_argument("--only",nargs="+",help="case names, e.g. base-00 quality-16 space-age-31")
    args=parser.parse_args()
    release=args.package.resolve()
    info=read_manifest(release)
    series=info["factorio_version"]
    if info["name"]!=DIRECTOR or series not in PATCHES:
        parser.error("requires a packed Factorio 2.0 or 2.1 Enemy Director ZIP")
    archives=originals(args.originals.resolve(),series)
    archives[DIRECTOR]=release
    exe=args.exe.resolve()
    if not exe.is_file():
        parser.error(f"Supply the Factorio {PATCHES[series]} executable with --exe or FACTORIO_EXE")
    runner=Path(__file__)
    identity=dict(archive=digest(release),engine=digest(exe),runner=digest(runner),fixture=digest(runner.with_name("compat_mods_fixture.lua")))
    key=hashlib.sha256(json.dumps(identity,sort_keys=True).encode()).hexdigest()[:14]
    out=args.output.resolve()/key
    selected=cases()
    if args.only:
        requested=set(args.only)
        selected=[c for c in selected if c[0] in requested]
        if requested!={c[0] for c in selected}:
            parser.error("unknown case")
    required = set().union(*(active_mods(profile, mask, series) for _, profile, mask, _, _ in selected))
    data = exe.parents[2] / "data"
    missing = sorted(name for name in required & {"quality", "recycler", "elevated-rails", "space-age"}
                     if not (data / name / "info.json").is_file())
    if missing:
        parser.error("This engine installation lacks built-in test data: " + ", ".join(missing)
                     + ". Supply the matching official headless or expansion installation.")
    print(out,flush=True)
    with ThreadPoolExecutor(args.workers) as pool:
        futures=[pool.submit(run_case,exe,archives,out,*c,series=series) for c in selected]
        results=[]
        for f in as_completed(futures):
            row=f.result()
            results.append(row)
            if not row["passed"] or len(results)%16==0:
                print(len(results),row["key"],row.get("error","passed"),flush=True)
    passed=sum(row["passed"] for row in results)
    name="selection.json" if args.only else "matrix.json"
    save_json(out/name,dict(archive=release.name,engine=PATCHES[series],hashes=identity,pins=SERIES_PINS[series],passed=passed,total=len(results),cases=sorted(results,key=lambda x:x["key"])))
    print(f"{passed}/{len(selected)} passed",flush=True)
    return 0 if passed==len(selected) else 1


if __name__=="__main__":
    raise SystemExit(main())
