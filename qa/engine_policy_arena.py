"""Matched Windows policy comparison on Factorio 2.0.77 or 2.1.25+.

Supply --zip and --factorio. For model arms also supply --assets (installed llama.cpp
and GGUF directory), --host (EnemyDirector.Host.dll) and --device. Optional --profiles
and --alias use an approved host profile for the brain arm. Without them that arm
uses a deterministic strategy endpoint and records this in the result. Each invocation
writes its own result; group equal seed/archive/scene hashes before comparisons.
"""
import argparse
from contextlib import ExitStack
from hashlib import sha256
from http.server import ThreadingHTTPServer
import json
from math import ceil
import os
from pathlib import Path
import secrets
import re
import shutil
import socket
import subprocess
import tarfile
import tempfile
import threading
import time
from uuid import uuid4
from zipfile import ZipFile

from HostChecks.check_console_transport import command
from compare_policy_arena import compare
from engine_brain_check import Planner
from engine_model_run import runtime_settings, stage
from policy_layouts import FAMILIES, ROTATIONS, specification
from HostChecks.runtime_fixture import app_command, seed_runtime_fixture
from live_model_game import game, LOOPBACK, ROOT, write_json


def fixed_choice(role, options):
    # Prespecified and identical across runs. Use only ordinary legal offers.
    priorities = ('raid:', 'defend:', 'lead:', 'scout:', 'wait') if role == 'operation' else ('continue', 'press', 'attack', 'hold')
    return next((key for prefix in priorities for key in options if key.startswith(prefix)), options[0])


class Fixed:
    def __init__(self):
        self.challenge, self.world, self.session = (uuid4().hex for _ in range(3))

    def reply(self, p):
        if p['kind']=='hello':
            if p['world']=='new' and p.get('challenge')!=self.challenge:
                return dict(kind='challenge',world='new',boot=p['boot'],challenge=self.challenge)
            return dict(kind='ready',world=p['world'],boot=p['boot'],challenge=self.challenge,worldId=self.world,
                        session=self.session,roles=dict(tactic='ready',operation='ready',brain='off'))
        if p['kind']=='episode':
            return dict(kind='ack',world=self.world,session=self.session,id=p['id'],checkpoint=p['checkpoint'])
        if p['kind']=='observe' and p['role'] in ('operation','tactic'):
            fields={k:p[k] for k in ('world','session','request','group','role','generation','tick','expires')}
            return dict(fields,kind='choice',option=fixed_choice(p['role'],[o['id'] for o in p['options']]))


def warm_host(process,port):
    # A separate empty session absorbs first-launch compilation. The benchmark
    # world still starts at the same tick and pays for its own in-game choices.
    hello=dict(v=1,kind='hello',world='arena-prewarm',boot=uuid4().hex,tick=0,
        checkpoint='root',experience=False,brain='off')
    limit=time.monotonic()+210
    with socket.socket(type=socket.SOCK_DGRAM) as peer:
        peer.bind((LOOPBACK,0))
        peer.settimeout(.5)
        while time.monotonic()<limit:
            if process.poll() is not None: raise RuntimeError('Model host exited before warmup')
            peer.sendto(json.dumps(hello).encode(),(LOOPBACK,port))
            try: payload,source=peer.recvfrom(1201)
            except (TimeoutError,ConnectionResetError): continue
            if source!=(LOOPBACK,port) or len(payload)>1200: continue
            response=json.loads(payload)
            if response.get('boot')!=hello['boot']: continue
            if response['kind']=='challenge':
                hello['challenge']=response['challenge']
            elif response['kind'] in ('ready','loading'):
                hello.pop('challenge',None)
                hello['session']=response['session']
                roles=response.get('roles',{})
                if roles.get('tactic')==roles.get('operation')=='ready': return
            time.sleep(.1)
    raise TimeoutError('Both local model roles must warm before the common arena opening')


def host_timing(data):
    """Summarize only bounded role/result metadata for this isolated host run."""
    samples={}
    outcomes={}
    pattern=re.compile(r'\bdecision metric session=[0-9a-f]+ mode=(?:dual|compact) backend=[a-z]+ '
        r'role=(operation|tactic|plan) result=([a-z-]+) ms=(\d+)$')
    for name in ('host.log.1','host.log'):
        path=data/name
        if not path.exists(): continue
        for line in path.read_text(encoding='utf-8-sig',errors='replace').splitlines():
            match=pattern.search(line)
            if match:
                role,result,ms=match.groups()
                counts=outcomes.setdefault(role,{})
                counts[result]=counts.get(result,0)+1
                if result=='sent': samples.setdefault(role,[]).append(int(ms))
    report={}
    for role,counts in outcomes.items():
        ordered=sorted(samples.get(role,[]))
        def percentile(fraction):
            return ordered[ceil(len(ordered)*fraction)-1] if ordered else None
        report[role]=dict(outcomes=counts,sent_p50_ms=percentile(.5),sent_p95_ms=percentile(.95))
    return report


def run(args,root):
    model=args.mode in ('dual','compact','brain')
    if model and not (args.assets and args.host):
        raise ValueError('Model arms require --host and --assets')
    brain=args.mode=='brain'
    if bool(args.profiles)!=bool(args.alias) or args.alias and not brain:
        raise ValueError('--profiles and --alias belong together on the brain arm')
    archive=args.zip.resolve(strict=True)
    design=specification(args.family,args.rotation)
    cfg=stage(root,archive,args.factorio.resolve(strict=True),brain_profile=(args.alias or 'qa-planner') if brain else None)
    version=tuple(map(int,cfg['game_version'].split('.')))
    if not (version==(2,0,77) or version[:2]==(2,1) and version[2]>=25):
        raise ValueError('Expected Factorio 2.0.77 or 2.1.25+')
    with ZipFile(archive) as bundle:
        metadata=json.loads(bundle.read(archive.stem+'/info.json'))
    if metadata['name']!='factorio-enemy-director' or metadata['factorio_version']!=cfg['game_version'].rsplit('.',1)[0]:
        raise ValueError('Game mod ZIP and engine release track do not match')
    cfg['map_seed']=design['seed']
    cfg['family'],cfg['rotation'],cfg['split']=args.family,args.rotation,design['split']
    mods=root/'world/mods'
    fixture=mods/'engine-model-scene_1.0.0'
    lua=Path(__file__).with_name('engine-model')/'policy-arena.lua'
    (fixture/'control.lua').write_bytes(lua.read_bytes())
    opening=json.dumps(design['opening'],separators=(',',':'))
    (fixture/'qa-config.lua').write_text(f"return {{policy='{args.mode}',opening='{opening}'}}\n",encoding='ascii')
    if args.mode=='vanilla':
        info=json.loads((fixture/'info.json').read_bytes())
        info['dependencies']=['base = '+cfg['game_version']]
        write_json(fixture/'info.json',info)
        menu=json.loads((mods/'mod-list.json').read_bytes())
        next(m for m in menu['mods'] if m['name']=='factorio-enemy-director')['enabled']=False
        write_json(mods/'mod-list.json',menu)
    elif args.mode=='reference':
        cfg['settings']['fed-reference-mode']=True
        (mods/'mod-settings.dat').write_bytes(runtime_settings(cfg['game_version'],cfg['settings']))
    write_json(root/'run.json',cfg)
    info=dict(seed=design['seed'],family=args.family,rotation=args.rotation,split=design['split'],
              archive_sha256=cfg['archive_sha256'],scene_sha256=sha256(lua.read_bytes()).hexdigest(),
              game=cfg['game_version'],mode=args.mode,endpoint='off')
    report=root/'world/script-output/policy-arena.json'
    with socket.socket() as reserve:
        reserve.bind((LOOPBACK,0))
        port=reserve.getsockname()[1]
    password=secrets.token_hex(24)
    with ExitStack() as stack:
        wire=None
        if args.mode=='fixed':
            fixed=Fixed()
            wire=stack.enter_context(socket.socket(type=socket.SOCK_DGRAM))
            wire.bind((LOOPBACK,cfg['host_port']))
            wire.settimeout(.12)
        host=None
        if model:
            data=root/'host-data'
            data.mkdir()
            if brain:
                if args.alias:
                    registry=json.loads(args.profiles.read_bytes())
                    profile,=[p for p in registry if p['id']==args.alias]
                    if set(profile)-{'id','baseUrl','model','vision','contextTokens','timeoutSeconds','credentialTarget'}:
                        raise ValueError('Expected a host registry containing only supported profile fields')
                    write_json(data/'profiles.json',[profile])
                    info['endpoint']='user-approved '+args.alias
                    declared={k:profile.get(k) for k in ('model','vision','contextTokens','timeoutSeconds')}
                    info['strategy_config_sha256']=sha256(json.dumps(declared,sort_keys=True).encode()).hexdigest()
                else:
                    http=stack.enter_context(ThreadingHTTPServer((LOOPBACK,0),Planner))
                    http.history=[]
                    http.directive='focus'
                    threading.Thread(target=http.serve_forever,daemon=True).start()
                    stack.callback(http.shutdown)
                    write_json(data/'profiles.json',[dict(id='qa-planner',baseUrl=f'http://{LOOPBACK}:{http.server_port}/v1',
                        model='controlled-planner',vision=False,contextTokens=8192,timeoutSeconds=5)])
                    info['endpoint']='controlled: focus when offered'
            binary=args.host.resolve(strict=True)
            seed_runtime_fixture(binary,data)
            key=root/'console-session.key'
            key.write_text(password,encoding='ascii')
            stack.callback(key.unlink,missing_ok=True)
            cmd=[*app_command(binary),'--assets',str(args.assets.resolve(strict=True)),'--data',str(data),
                 '--device',args.device,'--port',str(cfg['host_port']),'--legacy-rcon-port',str(port),
                 '--legacy-rcon-password-file',str(key),'--model-mode','compact' if args.mode=='compact' else 'dual']
            log=stack.enter_context((root/'host-console.log').open('wb'))
            host=subprocess.Popen(cmd,stdout=log,stderr=log,stdin=subprocess.DEVNULL,
                                  creationflags=subprocess.CREATE_NO_WINDOW)
            def stop():
                if host.poll() is None: host.terminate()
                host.wait(timeout=10)
            stack.callback(stop)
            info.update(host_sha256=sha256(binary.read_bytes()).hexdigest(),device=args.device)
            started=time.monotonic()
            warm_host(host,cfg['host_port'])
            info['warmup_seconds']=round(time.monotonic()-started,2)
        with game(root,cfg['command'],cfg['map_seed'],cfg['game_port'] if args.mode!='vanilla' else None,info,
                  rcon_port=port,password=password,create_timeout=240) as srv:
            deadline=time.monotonic()+240
            while not report.is_file():
                if srv.poll() is not None or host and host.poll() is not None:
                    raise RuntimeError('Process exited early; see private log in '+str(root))
                if time.monotonic()>deadline: raise TimeoutError('No fixed-window engine report in '+str(root))
                if wire is None:
                    time.sleep(.12)
                    continue
                try: data,addr=wire.recvfrom(1201)
                except TimeoutError: continue
                if addr[0]!=LOOPBACK or len(data)>1200: continue
                reply=fixed.reply(json.loads(data))
                if reply:
                    payload=json.dumps(dict(reply,v=1),separators=(',',':'))
                    if cfg['console_reply']:
                        command(port,password,'/enemy-director-input '+payload)
                    else:
                        wire.sendto(payload.encode(),(LOOPBACK,cfg['game_port']))
        info['arena']=json.loads(report.read_bytes())
        if info['game_exit']!=0: raise RuntimeError('Engine did not exit cleanly')
        if brain and not args.profiles: info['controlled_endpoint_requests']=len(http.history)
    if model: info['host_decisions']=host_timing(data)
    write_json(root/'result.json',info)
    print(json.dumps({k:v for k,v in info['arena'].items() if k!='choices'},ensure_ascii=True),flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mode',required=True,nargs='+',choices=('vanilla','fixed','reference','compact','dual','brain'),
        help='One arm or a sequential matched batch. Only one model host runs at a time.')
    parser.add_argument('--family',choices=FAMILIES,default='reference')
    parser.add_argument('--rotation',type=int,choices=ROTATIONS,default=0)
    parser.add_argument('--zip',required=True,type=Path)
    parser.add_argument('--expected-zip-sha256',help='Refuse a mismatched candidate before launching the engine')
    engine=parser.add_mutually_exclusive_group(required=True)
    engine.add_argument('--factorio',type=Path)
    engine.add_argument('--headless-archive',type=Path,help='Official Linux headless archive for the vanilla, reference and fixed controls')
    for name in ('assets','host','profiles'): parser.add_argument('--'+name,type=Path)
    parser.add_argument('--device',default='CUDA0')
    parser.add_argument('--alias')
    parser.add_argument('--output-dir',type=Path,default=ROOT/'out/policy-arena',help='Private save and results directory')
    args=parser.parse_args()
    modes=args.mode
    if len(set(modes))!=len(modes): parser.error('A matched batch requires unique policies')
    if bool(args.profiles)!=bool(args.alias) or args.alias and 'brain' not in modes:
        parser.error('An endpoint profile belongs to the brain arm')
    if any(m in ('dual','compact','brain') for m in modes) and not (args.assets and args.host):
        parser.error('The local model arms require --assets and --host')
    output=args.output_dir.resolve()/uuid4().hex[:12]
    output.mkdir(parents=True)
    print(output,flush=True)
    # Release builds can replace the public output path while a cohort runs.
    # All arms load this one private copy from start to finish.
    inputs=output/'inputs'
    inputs.mkdir()
    pinned=inputs/args.zip.name
    shutil.copyfile(args.zip,pinned)
    if args.expected_zip_sha256 and sha256(pinned.read_bytes()).hexdigest()!=args.expected_zip_sha256.lower():
        parser.error('Game archive differs from the expected SHA-256')
    args.zip=pinned
    if args.host:
        binary=args.host.resolve(strict=True)
        for file in (binary,binary.with_suffix('.deps.json'),binary.with_suffix('.runtimeconfig.json'),
                     binary.with_name('.NET-LICENSE.txt')):
            if file.is_file(): shutil.copyfile(file,inputs/file.name)
        args.host=inputs/binary.name
    with ExitStack() as stack:
        scratch_root=None
        if args.headless_archive:
            if os.name=='nt' or any(m not in ('vanilla','reference','fixed') for m in modes):
                parser.error('--headless-archive runs control policies on Linux or WSL')
            directory=stack.enter_context(tempfile.TemporaryDirectory(prefix='director-arena-'))
            with tarfile.open(args.headless_archive) as archive:
                archive.extractall(directory,filter='data')
            args.factorio=Path(directory)/'factorio/bin/x64/factorio'
            scratch_root=Path(directory)
        reports=[]
        for mode in modes:
            policy=argparse.Namespace(**vars(args))
            policy.mode=mode
            if mode!='brain': policy.profiles=policy.alias=None
            result=output/mode if len(modes)>1 else output
            result.mkdir(exist_ok=True)
            # WSL keeps maps and saves off the Windows-mounted filesystem.
            work=scratch_root/mode if scratch_root else result
            work.mkdir(exist_ok=True)
            try:
                run(policy,work)
            finally:
                if scratch_root:
                    for name in ('run.json','result.json','create.log','game.log'):
                        if (work/name).is_file(): shutil.copyfile(work/name,result/name)
            reports.append(result/'result.json')
        if len(reports)>1: write_json(output/'comparison.json',compare(reports))
