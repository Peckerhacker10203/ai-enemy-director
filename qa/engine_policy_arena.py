"""Matched real-engine policy comparison. Expects licensed Factorio 2.0.77 on Windows.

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
from pathlib import Path
import secrets
import socket
import subprocess
import threading
import time
from uuid import uuid4

from HostChecks.check_console_transport import command
from engine_brain_check import Planner
from engine_model_run import stage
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


def run(args):
    root=ROOT/'out/policy-arena'/uuid4().hex[:12]
    root.mkdir(parents=True)
    print(root,flush=True)
    model=args.mode in ('dual','compact','brain')
    if model and not (args.assets and args.host):
        raise ValueError('Model arms require --host and --assets')
    brain=args.mode=='brain'
    if bool(args.profiles)!=bool(args.alias) or args.alias and not brain:
        raise ValueError('--profiles and --alias belong together on the brain arm')
    archive=args.zip.resolve(strict=True)
    cfg=stage(root,archive,args.factorio.resolve(strict=True),brain_profile=(args.alias or 'qa-planner') if brain else None)
    if cfg['game_version']!='2.0.77': raise ValueError('This comparison uses Factorio 2.0.77')
    mods=root/'world/mods'
    fixture=mods/'engine-model-scene_1.0.0'
    lua=Path(__file__).with_name('engine-model')/'policy-arena.lua'
    (fixture/'control.lua').write_bytes(lua.read_bytes())
    (fixture/'qa-config.lua').write_text("return {policy='"+args.mode+"'}\n",encoding='ascii')
    if args.mode=='vanilla':
        info=json.loads((fixture/'info.json').read_bytes())
        info['dependencies']=['base = 2.0.77']
        write_json(fixture/'info.json',info)
        menu=json.loads((mods/'mod-list.json').read_bytes())
        next(m for m in menu['mods'] if m['name']=='factorio-enemy-director')['enabled']=False
        write_json(mods/'mod-list.json',menu)
    info=dict(seed=cfg['map_seed'],archive_sha256=cfg['archive_sha256'],scene_sha256=sha256(lua.read_bytes()).hexdigest(),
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
                else:
                    http=stack.enter_context(ThreadingHTTPServer((LOOPBACK,0),Planner))
                    http.history=[]
                    threading.Thread(target=http.serve_forever,daemon=True).start()
                    stack.callback(http.shutdown)
                    write_json(data/'profiles.json',[dict(id='qa-planner',baseUrl=f'http://{LOOPBACK}:{http.server_port}/v1',
                        model='controlled-planner',vision=False,contextTokens=8192,timeoutSeconds=5)])
                    info['endpoint']='controlled: pressure when offered'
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
        with game(root,cfg['command'],cfg['map_seed'],cfg['game_port'] if args.mode!='vanilla' else None,info,
                  rcon_port=port,password=password) as srv:
            deadline=time.monotonic()+140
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
                    command(port,password,'/enemy-director-input '+json.dumps(dict(reply,v=1),separators=(',',':')))
        info['arena']=json.loads(report.read_bytes())
        if info['game_exit']!=0: raise RuntimeError('Engine did not exit cleanly')
        if brain and not args.profiles: info['controlled_endpoint_requests']=len(http.history)
    write_json(root/'result.json',info)
    print(json.dumps({k:v for k,v in info['arena'].items() if k!='choices'},ensure_ascii=True),flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mode',required=True,choices=('vanilla','fixed','compact','dual','brain'))
    for name in ('zip','factorio'): parser.add_argument('--'+name,required=True,type=Path)
    for name in ('assets','host','profiles'): parser.add_argument('--'+name,type=Path)
    parser.add_argument('--device',default='CUDA0')
    parser.add_argument('--alias')
    run(parser.parse_args())
