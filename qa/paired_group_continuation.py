"""Resume real end saves and follow the two identified native groups without issuing orders."""
import argparse
from contextlib import ExitStack
import json
from pathlib import Path
from zipfile import ZipFile
import re
import secrets
import shutil
import socket

import paired_campaign as campaign


IDS = ('236431412', '386642723')


def lua_lookup(keys):
    if any(not str(k).isdigit() for k in keys):
        raise ValueError('Expected numeric Factorio group identities')
    return '{' + ','.join(f'["{k}"]=true' for k in keys) + '}'


def prepare(args):
    old = args.arm.resolve()
    result = json.loads((old / 'result.json').read_bytes())
    assert result['success'] and result['arm'] in {'vanilla', 'director'}
    end = result['observations']['end_tick']
    diag = result['megabase_diagnostics']
    initial = json.loads(args.start_groups.read_bytes())
    paid = {str(e['group']) for e in diag['trace'] if e['event'] == 'departure'}
    source = old / 'world/saves/input.zip'
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=args.refresh)
    old_manifest=out/'prepared.json'
    if args.refresh:
        original=json.loads(old_manifest.read_bytes())
        if original['original_arm']!=str(old) or original['end_save_sha256']!=campaign.sha(source):
            raise ValueError('Existing input does not match the selected saved arm')
        if (out/'prepared-v1.json').exists() or (out/'input-v2.zip').exists():
            raise ValueError('This prepared input already has a revision')
    fixture = Path(__file__).with_name('paired-group-continuation.lua')
    header = (f'local group_cutoff={end}\nlocal group_limit=3600\n' +
              'local group_ids={' + ','.join(f'"{g}"' for g in IDS) + '}\n' +
              f'local group_paid={lua_lookup(paid)}\nlocal group_initial={lua_lookup(initial["groups"])}\n')
    observer = out / ('observer-with-header-v2.lua' if args.refresh else 'observer-with-header.lua')
    observer.write_bytes(header.encode('ascii') + fixture.read_bytes())
    campaign.MEGA_DIAGNOSTICS = observer
    target = out / ('input-v2.zip' if args.refresh else 'input.zip')
    digest = campaign.instrument(source, target, 1, False, False, inspection=True, geometry_snapshot=True)
    meta = {k:result.get(k) for k in ('engine','arm','input_sha256','mod_sha256','host_zip_sha256','host_port','models','loaded_mods')}
    meta.update(original_arm=str(old),end_save_sha256=campaign.sha(source),resumed_input_sha256=campaign.sha(target),
                observer_sha256=digest,earlier_cutoff=end,group_ids=IDS,original_initial_groups_sha256=campaign.sha(args.start_groups))
    if result['arm']=='director':
        meta['game_port']=int(re.search(r'--enable-lua-udp[^\d]{1,10}(\d+)',(old/'game.log').read_text(errors='replace'))[1])
    meta['resumed_input_file']=target.name
    meta['max_additional_ticks']=3600
    if args.refresh:
        shutil.copyfile(old_manifest,out/'prepared-v1.json')
    incoming=out/'prepared-next.json';campaign.write_json(incoming,meta);incoming.replace(old_manifest)
    print('Prepared group continuation',meta['engine'],meta['arm'],flush=True)


def run(args):
    prepared = args.prepared.resolve()
    meta = json.loads((prepared/'prepared.json').read_bytes())
    source = prepared/meta.get('resumed_input_file','input.zip')
    if meta.get('max_additional_ticks')!=3600:
        raise ValueError('This study requires a prepared cap of 3600 additional ticks')
    with ZipFile(source) as frozen:
        filename,=[n for n in frozen.namelist() if n.count('/')==1 and n.endswith('/control.lua')]
        lua=frozen.read(filename).split(campaign.MARKER)[-1]
        if re.findall(rb'(?m)^local group_limit=(\d+)\s*$',lua)!=[b'3600']:
            raise ValueError('The in-save observer cap is not exactly 3600 ticks')
    assert campaign.sha(source)==meta['resumed_input_sha256']
    out=args.output.resolve();out.mkdir(parents=True, exist_ok=False)
    live=meta['arm']=='director'
    cmd,version,mods=campaign.stage(out,args.factorio.resolve(),live)
    assert version==meta['engine']
    for file in (Path(meta['original_arm'])/'world/mods').iterdir():
        if file.is_file(): shutil.copyfile(file,mods/file.name)
    cfg={**meta,'success':False}
    save=out/'world/saves/input.zip';shutil.copyfile(source,save)
    rcon_port,=campaign.ports(socket.SOCK_STREAM,1)
    password=secrets.token_hex(24)
    try:
        with ExitStack() as stack:
            host=None
            if live:
                if campaign.sha(args.host_zip)!=meta['host_zip_sha256']:
                    raise ValueError('Expected the exact host archive from the first window')
                host=stack.enter_context(campaign.host_process(args,out,cfg,rcon_port,password))
            server=stack.enter_context(campaign.game(out,cmd,0,meta.get('game_port'),cfg,rcon_port=rcon_port,password=password,supplied_save=save))
            def complete(row):
                if host and host.poll() is not None: raise RuntimeError('Live model host stopped')
                return row['complete']
            cfg['observation']=campaign.await_output(out,server,'paired-group-continuation.json',3200,finished=complete)
        obs=cfg['observation']
        assert cfg['game_exit']==0 and obs['speed']==1 and set(obs['mods'])==set(meta['loaded_mods'])
        assert obs['max_ticks']==3600 and 0<=obs['elapsed_ticks']<=3600 and (not obs['censored'] or obs['elapsed_ticks']==3600)
        if live:
            log=(out/'host-data/host.log').read_text(errors='replace')
            for role,model in meta['models'].items():
                expected=f"{role} ready model={model['file']} sha256={model['sha256']}"
                if expected not in log: raise RuntimeError(f'Unverified model {role}')
            if obs['elapsed_ticks']>=600 and (obs['director']['status']!='ready' or obs['director']['roles']!={'tactic':'ready','operation':'ready','brain':'off'}):
                raise RuntimeError('Live host did not resume the saved model roles')
        cfg['success']=True
    finally:
        campaign.write_json(out/'result.json',cfg)
    print('Group continuation',version,meta['arm'],obs['elapsed_ticks'],'censored',obs['censored'],flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    commands=parser.add_subparsers(required=True)
    setup=commands.add_parser('prepare');setup.set_defaults(action=prepare)
    setup.add_argument('--refresh',action='store_true')
    for k in ('arm','start-groups','output'):setup.add_argument('--'+k,type=Path,required=True)
    live=commands.add_parser('run');live.set_defaults(action=run)
    for k in ('prepared','factorio','output'):live.add_argument('--'+k,type=Path,required=True)
    for k in ('host-zip','installation','dotnet'):live.add_argument('--'+k,type=Path)
    args=parser.parse_args();args.action(args)
