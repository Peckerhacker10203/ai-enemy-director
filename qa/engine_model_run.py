"""Exercise the production ZIP, Windows host and CUDA workers in a private headless save.

To replay the combined integration check on Windows with an installed model cache:
python qa/engine_model_run.py --factorio FACTORIO_EXE --zip GAME_ZIP --host-exe HOST_DLL
    --installed-host MODEL_INSTALL --combat-mods PINNED_COMBAT_ZIP_DIRECTORY
    --smart SMART_ENEMIES_ZIP --output PRIVATE_QA_DIRECTORY
Run the command on one line. Set DIRECTOR_TEST_DOTNET if the host needs a private .NET runtime.
"""
import argparse
from contextlib import ExitStack, closing
import hashlib
import json
from pathlib import Path
import re
import secrets
import shutil
import socket
import sqlite3
import struct
import subprocess
import time
from uuid import uuid4
import zipfile

from live_model_game import ROOT, LOOPBACK, game, write_json


def prop_string(text):
    raw = text.encode('utf-8')
    return b'\0' + bytes([len(raw)]) + raw if raw else b'\1'


def prop_dict(fields):
    return b'\5\0' + struct.pack('<I', len(fields)) + b''.join(prop_string(k) + v for k, v in fields.items())


def runtime_settings(version, overrides):
    def encode(value):
        if isinstance(value, bool):
            return b'\1\0' + bytes([value])
        if isinstance(value, int):
            return b'\2\0' + struct.pack('<d', value)
        return b'\3\0' + prop_string(value)
    active = {k: prop_dict({'value': encode(v)}) for k, v in overrides.items()}
    major, minor, patch = map(int, version.split('.'))
    return struct.pack('<4H?', major, minor, patch, 0, False) + prop_dict(
        {'startup': prop_dict({}), 'runtime-global': prop_dict(active), 'runtime-per-user': prop_dict({})})


def stage(folder, archive, exe, large=False, joint=False, brain_profile=None, ports=None, neighbor_defense=False,
          normal_damage=False, defer_profile=False, fortified=False, shared_sector=False):
    data = exe.parents[2] / 'data'
    world = folder / 'world'
    mods = world / 'mods'
    scene = mods / 'engine-model-scene_1.0.0'
    scene.mkdir(parents=True)
    (world/'saves').mkdir()
    if ports is None:
        with ExitStack() as reservations:
            ports = []
            for _ in range(2):
                s = reservations.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
                s.bind((LOOPBACK, 0))
                ports.append(s.getsockname()[1])
    host_port, game_port = ports
    shutil.copy2(archive, mods / archive.name)
    shutil.copy2(ROOT / 'qa/engine-model/control.lua', scene / 'control.lua')
    version = json.loads((data / 'base/info.json').read_bytes())['version']
    console_reply = tuple(map(int,version.split('.'))) < (2,1,25)
    if brain_profile and not re.fullmatch(r'[A-Za-z0-9_.:-]{1,96}', brain_profile):
        raise ValueError('Expected a valid host profile alias')
    delayed = json.dumps(brain_profile) if defer_profile and brain_profile else 'nil'
    (scene / 'qa-config.lua').write_text(
        f'return {{port={host_port}, large={str(large).lower()}, joint={str(joint).lower()}, '
        f'console_reply={str(console_reply).lower()}, brain={str(bool(brain_profile)).lower()}, '
        f'neighbor_defense={str(neighbor_defense).lower()}, normal_damage={str(normal_damage).lower()}, '
        f'live_profile={delayed}, fortified={str(fortified).lower()}, shared_sector={str(shared_sector).lower()}}}\n', encoding='ascii')
    write_json(scene / 'info.json', dict(name='engine-model-scene', version='1.0.0',
        title='Private model measurement', author='QA', factorio_version=version.rsplit('.',1)[0],
        dependencies=['base = '+version, 'factorio-enemy-director >= 0.4.0']))
    disabled = [name for name in ('space-age','quality','elevated-rails','recycler') if (data/name).is_dir()]
    write_json(mods / 'mod-list.json', {'mods': [dict(name=n, enabled=n not in disabled)
        for n in ('base', 'factorio-enemy-director', 'engine-model-scene', *disabled)]})
    settings = {'fed-host-port': host_port, 'fed-game-port': game_port, 'fed-reference-mode': False,
        'fed-difficulty': 'nightmare', 'fed-dynamic-pauses': False, 'fed-wave-income': 20}
    if brain_profile:
        settings.update({'fed-brain-profile':'off' if defer_profile else brain_profile, 'fed-brain-images':True})
    (mods/'mod-settings.dat').write_bytes(runtime_settings(version, settings))
    ini = folder/'config.ini'
    ini.write_text(f'[path]\nread-data={data.as_posix()}\nwrite-data={world.as_posix()}\n'
                   '[other]\nenable-crash-log-uploading=false\n', encoding='utf-8')
    configuration = json.loads((data / 'server-settings.example.json').read_bytes())
    configuration.update(name='Private model measurement', visibility={'public': False, 'lan': False},
        require_user_verification=False, auto_pause=False, autosave_interval=0, non_blocking_saving=False)
    write_json(folder/'server.json', configuration)
    config = dict(command=[str(exe), '--config', str(ini), '--mod-directory', str(mods)],
        host_port=host_port, game_port=game_port, game_version=version, map_seed=104729,
        archive=archive.name, archive_sha256=hashlib.sha256(archive.read_bytes()).hexdigest(), settings=settings,
        large=large, joint=joint, console_reply=console_reply, normal_damage=normal_damage,
        activate_profile=brain_profile if defer_profile else None, fortified=fortified, shared_sector=shared_sector)
    write_json(folder/'run.json', config)
    return config


def enable_combat_mods(folder, cfg, directory, smart=None):
    """Enable the five combat integrations, their dependencies and optional Smart Enemies."""
    from compat_mods_matrix import SERIES_PINS
    from smart_enemies_native import SMART
    mods=folder/'world/mods'
    series=cfg['game_version'].rsplit('.',1)[0]
    pins=SERIES_PINS[series]
    manifest=directory/'verified.json'
    if not smart and manifest.is_file():
        rows=json.loads(manifest.read_bytes())
        if len(rows)!=len(pins) or {r['name'] for r in rows}!=set(pins):
            raise ValueError('Expected the five combat mods and boblibrary in verified.json')
        pins={r['name']:(r['version'],r['sha1']) for r in rows}
    archives={name:(directory/f'{name}_{version}.zip',version,checksum)
              for name,(version,checksum) in pins.items()}
    if smart:
        version,checksum=SMART[series]
        if smart.name!=f'smart-enemy-ai_{version}.zip':
            raise ValueError('Expected the pinned Smart Enemies release for this game version')
        archives['smart-enemy-ai']=(smart,version,checksum)
    cfg['combat_mods']={}
    cfg['partner_sha1']={}
    for name,(archive,version,checksum) in archives.items():
        payload=archive.read_bytes()
        if hashlib.sha1(payload).hexdigest()!=checksum:
            raise ValueError(f'Unexpected archive checksum: {archive.name}')
        (mods/archive.name).write_bytes(payload)
        cfg['combat_mods'][name]=version
        cfg['partner_sha1'][archive.name]=checksum
    menu=json.loads((mods/'mod-list.json').read_bytes())
    for row in menu['mods']:
        if row['name'] in ('quality','recycler'): row['enabled']=True
    menu['mods'].extend({'name':name,'enabled':True} for name in sorted(archives))
    write_json(mods/'mod-list.json',menu)


def joint_evidence(decisions, scene):
    records = []
    departures = {str(x['group']): x for x in scene.get('departures', [])}
    for row in decisions:
        if row['role'] != 'operation' or 'taken' not in row:
            continue
        offered = [option for option in row.get('options', []) if re.fullmatch(r'joint:\d+:\d+', option)]
        if not offered:
            continue
        record = dict(request=row['request'], taken=row['taken'], offered=offered, chosen=row['option'],
                      selected=row['option'] in offered, groups=[])
        records.append(record)
        if not record['selected']:
            continue
        groups = {}
        for cmd in scene.get('commands', []):
            order = cmd.get('joint_order')
            if not order or not re.fullmatch(fr"joint:\d+:{row['taken']}", order):
                continue
            if record.setdefault('joint_order', order) != order:
                raise ValueError('Two assignment generations matched the same choice tick')
            group = cmd['id']
            if group not in groups:
                groups[group] = dict(group=group, started=cmd['started'], committed=cmd['committed'],
                                     goal=cmd['goal'], area=cmd.get('target_area'), max_physical=0)
                departure = departures.get(str(group))
                if departure and departure['tick'] == cmd['started']:
                    groups[group]['departure'] = departure
                hit = scene.get('first_hits', {}).get(str(group))
                if hit is not None:
                    groups[group]['first_hit'] = hit
            groups[group]['max_physical'] = max(groups[group]['max_physical'], cmd.get('physical', 0))
        record['groups'] = sorted(groups.values(), key=lambda g: (g['started'], g['group']))
        record['peak'] = (scene.get('joint_peaks') or {}).get(record.get('joint_order'))
    return records


def fought_on_all_fronts(row):
    if not row.get('selected') or row['chosen'] != 'joint:3:60':
        return False
    peak = row.get('peak') or {}
    groups = row['groups']
    if peak.get('animals') != 180 or peak.get('fronts') != 3 or len(groups) != 3:
        return False
    if any(len({group.get(key) for group in groups} - {None}) != 3 for key in ('group','goal','area')):
        return False
    return all(group.get('first_hit') is not None and group['max_physical']==60 and group['committed']==60
               and group.get('departure',{}).get('recruits')==60 for group in groups)


def campaign_links(scene, decisions):
    """Join recorded IDs from Factorio. An echoed plan alone proves no execution."""
    plans={row['order']:row for row in scene.get('strategic_choices',[]) if row.get('order')}
    operations={row['order']:row for row in decisions if row['role']=='operation' and row.get('order')}
    outcomes={(row.get('group'),row.get('order')):row for row in scene.get('chain',[])
              if row['event']=='outcome'}
    links=[]
    for departure in scene.get('chain',[]):
        if departure['event']!='departure' or departure.get('recruits',0)<1:
            continue
        plan=plans.get(departure.get('plan'))
        order=operations.get(departure.get('order'))
        if (not plan or not order or order['option']!=departure.get('chosen')
                or not plan['tick']<=order['taken']<=departure['tick']):
            continue
        group=departure['group']
        result=outcomes.get((group,departure['order']),{})
        intent,selected=plan['chosen'],order['option']
        aligned=None
        if intent.startswith('focus:'):
            aligned=selected.startswith(('raid:', 'lead:')) and selected.rsplit(':',1)[-1]==intent.removeprefix('focus:')
        elif intent=='pressure':
            aligned=selected.startswith(('raid:', 'joint:', 'lead:'))
        # Reserve constrains cost for a short interval; the action ID alone
        # cannot prove compliance. Use the separately sampled bank/window.
        links.append(dict(plan=intent,plan_tick=plan['tick'],choice=selected,aligned=aligned,
            choice_tick=order['taken'],group=group,recruits=departure['recruits'],outcome=result.get('outcome'),
            first_hit=(scene.get('first_hits') or {}).get(group)))
    return links


def plan_limits(port, password):
    """Inspect only gameplay state in this disposable 2.0 server via its admin console."""
    from HostChecks.check_console_transport import command
    script = ("/silent-command __factorio-enemy-director__ "
              "local p=storage.fed_link.plan; local b=storage.fed_director; "
              "if not p or p.author~='mother-brain' or not p.enforced_until or game.tick>p.enforced_until "
              "then rcon.print('{}');return end; "
              "local offers={}; local c=storage.fed_combat; for _,v in ipairs(c and c.proposed or {}) do "
              "if v.kind=='objective' or v.kind=='lead' then offers[#offers+1]={id=v.id,capacity=v.capacity,"
              "restricted=type(v.label)=='string' and v.label:find('Keep the strategic reserve;',1,true)~=nil} end end; "
              "local change=storage.fed_link.last_constraint; "
              "rcon.print(helpers.table_to_json{tick=game.tick,plan=p.reference,intent=p.id,sector=p.sector,"
              "until_tick=p.enforced_until,floor=p.reserve_floor,credits=b.credits,spent=b.spent,offers=offers,"
              "proposal_plan=c and c.proposed_order and c.proposed_order.plan,focus=p.focus and p.focus.id,"
              "constraint=(change and change.plan==p.reference and change or nil)})")
    reply=command(port,password,script)
    if not reply.startswith('{'):
        # A fresh QA save can require a repeat of the first console script.
        reply=command(port,password,script)
    return json.loads(reply)


def reserve_evidence(snapshots, scene):
    """Report real bank values and departures during the plan's actual enforcement window."""
    plans={p['order']:p for p in scene.get('strategic_choices',[]) if p['chosen']=='reserve'}
    windows=[]
    for key,plan in plans.items():
        samples=[s for s in snapshots if s.get('plan')==key and s.get('floor',0)>0
                 and plan['tick']<=s['tick']<s['until_tick']]
        if not samples:
            continue
        until=samples[0]['until_tick']
        departures=[dict(choice=e.get('chosen'),paid=e['recruits'],tick=e['tick'])
                    for e in scene.get('chain',[]) if e.get('plan')==key and e['event']=='departure'
                    and plan['tick']<=e['tick']<until]
        constraints={}
        for sample in samples:
            event=sample.get('constraint')
            if event and event.get('reason')=='reserve' and plan['tick']<=event['tick']<until:
                constraints[(event['tick'],event['action'])]=event
        windows.append(dict(plan=key,from_tick=plan['tick'],until_tick=until,samples=len(samples),
                            floor=samples[0]['floor'],minimum_observed_bank=min(s['credits'] for s in samples),
                            first_observed_bank=samples[0]['credits'],last_observed_bank=samples[-1]['credits'],
                            capped_offers=[o for s in samples for o in s.get('offers',[]) if o.get('restricted')],
                            constraints=list(constraints.values()),departures=departures))
    return windows


def stored_lessons(folder):
    database=folder/'host-data/experience.sqlite3'
    if not database.is_file():
        return []
    with closing(sqlite3.connect(database.resolve().as_uri()+'?mode=ro',uri=True)) as conn:
        rows=conn.execute("""
            SELECT DISTINCT json_extract(card,'$.Lesson.Id'), json_extract(card,'$.Lesson.Mission'), tick
            FROM episodes WHERE json_type(card,'$.Lesson')='object' AND json_extract(card,'$.Lesson.Tick')=tick
            ORDER BY tick LIMIT 256
            """).fetchall()
    return [dict(lesson=lesson,mission=mission,tick=tick) for lesson,mission,tick in rows]


def summarize(folder, raw):
    logs = (folder/'game.log').read_text(encoding='utf-8', errors='replace')
    stamps = {int(tick): float(at) for at, tick in
        re.findall(r'^\s*(\d+\.\d+) Script .*?ED-MODEL-TICK (\d+)\s*$', logs, re.M)}
    comparisons = []
    for item in raw.get('choices', []):
        if 'taken' not in item:
            continue
        row = dict(item)
        if 'received' in row:
            row['receive_ticks'] = row['received'] - row['issued']
        row['consume_ticks'] = row['taken'] - row['issued']
        if row['issued'] in stamps and row['taken'] in stamps:
            row['consume_wall_ms'] = round(1000 * (stamps[row['taken']] - stamps[row['issued']]))
        for cmd in raw.get('commands', []):
            if row['role'] == 'operation' and cmd['started'] == row['taken'] and row['option'].startswith(('raid:', 'defend:')):
                if str(cmd['goal']) == row['option'].split(':')[-1]:
                    row['applied_group'] = cmd['id']
                    row['confirmed_members'] = cmd['committed']
            elif row['role'] == 'tactic' and str(cmd['id']) == row['group'] and cmd.get('choice')==row['option']:
                if cmd.get('order_tick')==row['taken']:
                    row['applied_group'] = cmd['id']
                elif cmd.get('order_tick',row['taken']) < row['taken'] and cmd['tick']<=row['taken']+15:
                    row['confirmed_existing_order'] = row['option']
        comparisons.append(row)
    host_log = (folder/'host-data/host.log').read_text(encoding='utf-8')
    gpu = [s for s in host_log.splitlines() if 'gpu_offload_verified=True' in s]
    host_ms = [(role, int(ms)) for role, ms in re.findall(r'choice role=(\w+) latency_ms=(\d+)', host_log)]
    return dict(scene=raw, decisions=comparisons, joint_offers=joint_evidence(comparisons, raw),
                strategic_links=campaign_links(raw,comparisons), gpu=gpu, host_ms=host_ms)


def run(folder, cfg, bundle, device, host_exe=None):
    from HostChecks.runtime_fixture import app_command, installed_host, seed_runtime_fixture
    host_exe = (host_exe or installed_host(bundle)).resolve()
    seed_runtime_fixture(host_exe, folder/'host-data')
    with host_exe.open('rb') as binary:
        host_digest = hashlib.file_digest(binary, 'sha256').hexdigest()
    info = {'map_seed': cfg['map_seed'], 'archive_sha256':cfg['archive_sha256'], 'device':device,
            'host_sha256':host_digest}
    report_path = folder/'world/script-output/engine-model.json'
    secret_file = folder/'rcon-session.key'
    rcon_port = password = None
    result = {}
    try:
        host_cmd = [*app_command(host_exe), '--assets', str(bundle), '--device', device,
                    '--port', str(cfg['host_port']), '--data', str(folder/'host-data'), '--lease-seconds', '8']
        if cfg.get('model_mode') == 'compact':
            host_cmd.extend(['--model-mode', 'compact'])
        if cfg['console_reply']:
            with socket.socket() as port:
                port.bind((LOOPBACK, 0))
                rcon_port = port.getsockname()[1]
            password = secrets.token_hex(24)
            secret_file.write_text(password, encoding='ascii')
            host_cmd.extend(['--legacy-rcon-port', str(rcon_port), '--legacy-rcon-password-file', str(secret_file)])
            info['reply_transport'] = 'authenticated loopback RCON'
        with (folder/'host-console.log').open('wb') as stream:
            host = subprocess.Popen(host_cmd, cwd=folder, stdin=subprocess.DEVNULL, stdout=stream,
                stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                with game(folder,cfg['command'],cfg['map_seed'],cfg['game_port'],info,
                          rcon_port=rcon_port,password=password) as engine:
                    activate=cfg.get('activate_profile')
                    snapshots=[]
                    sampled_tick=-1
                    timeout = time.monotonic()+max(290 if cfg['large'] or activate else 170, cfg.get('endurance', 0)*7+90)
                    while time.monotonic() < timeout:
                        if engine.poll() is not None or host.poll() is not None:
                            raise RuntimeError(f'Process exited early: engine {engine.poll()}, host {host.poll()}')
                        if report_path.exists():
                            try:
                                raw=json.loads(report_path.read_bytes())
                            except (UnicodeDecodeError, json.JSONDecodeError, PermissionError):
                                time.sleep(.05)
                                continue
                            if raw.get('phase')=='failed':
                                result['scene']=raw
                                raise AssertionError(raw['error'])
                            if activate and raw.get('phase')=='live':
                                from HostChecks.check_console_transport import command
                                command(rcon_port,password,'/enemy-director-profile '+activate)
                                activate=None
                            reported=raw.get('tick',0)
                            if (cfg.get('activate_profile') and rcon_port and raw.get('strategic_choices') and
                                    raw.get('phase')=='live' and reported>sampled_tick and len(snapshots)<120):
                                sampled_tick=reported
                                limits=plan_limits(rcon_port,password)
                                if limits:
                                    snapshots.append(limits)
                            save=folder/'world/saves/engine-model-proof.zip'
                            if raw.get('phase')=='complete' and save.exists() and zipfile.is_zipfile(save):
                                break
                        time.sleep(.20)
                    else:
                        raise TimeoutError('Private engine measurement reached its wall-clock deadline')
            finally:
                host.terminate()
                host.wait(timeout=10)
        result=summarize(folder, raw)
        if cfg.get('activate_profile'):
            result['stored_lessons']=stored_lessons(folder)
        if snapshots:
            result['observed_plan_limits']=snapshots
            result['reserve_windows']=reserve_evidence(snapshots,raw)
        with zipfile.ZipFile(save) as checkpoint:
            if checkpoint.testzip():
                raise AssertionError('Final private proof save has a corrupt entry')
        info['save_sha256']=hashlib.sha256(save.read_bytes()).hexdigest()
        workers = 1 if cfg.get('model_mode') == 'compact' else 2
        if info.get('game_exit') != 0 or len(result['gpu']) < workers:
            raise AssertionError(f'Clean engine exit or GPU confirmation for {workers} workers missing')
        if cfg.get('smart_ownership'):
            witness=raw.get('smart_ownership',{})
            loaded=witness.get('active',{})
            if any(loaded.get(n)!=v for n,v in cfg['combat_mods'].items()):
                raise AssertionError('Game did not confirm the pinned partner versions')
            if not (witness.get('declined') and witness.get('control_squad') and witness.get('retained_member')):
                raise AssertionError('Smart group adoption control or Director ownership confirmation missing')
            if not any(d['group']==witness['group'] and d['recruits']==witness['recruits']>0 for d in raw.get('departures',[])):
                raise AssertionError('No paid Director departure matched the group that Smart declined')
            result['smart_ownership_verified']=True
        if cfg.get('turret_fire'):
            counts,choice=raw['counters'],raw['choice']
            if not (raw['gun_damage']>0 and counts['observed']>0 and counts['asked']>0 and counts['applied']>0
                    and choice['id'] in choice['options'] and 'withdraw' in choice['options'] and raw['autonomous']
                    and any(role=='tactic' for role,_ in result['host_ms'])
                    and (choice['id']!='withdraw' or raw['withdrew']>0)):
                raise AssertionError('No verified Laya response to gun fire on the autonomous group')
        elif cfg.get('nest_defense') or cfg.get('neighbor_defense'):
            order, choice = raw['order'], raw['choice']
            if not (raw['alarms']>=2 and raw['hit']['group']==order['id'] and raw['hit']['damage']>0
                    and order['paid']>0 and order['started']==choice['tick']
                    and choice['id'] in choice['options'] and 'wait' in choice['options']
                    and any(role=='operation' for role,_ in result['host_ms'])):
                raise AssertionError('Missing freely selected, paid defense and damage to the observed attacker')
            if cfg.get('neighbor_defense'):
                relief=raw['relief']
                if not (choice['id']==relief['expected'] and relief['local_count']==relief['local_at_dispatch']==0 and raw['hit']['donor_member']
                        and relief['sent']==relief['spent_delta']==relief['credit_delta']==order['paid']
                        and relief['kept']>=3 and relief['native_guards']>=relief['sent']+3):
                    raise AssertionError('Paid responders must come from the observed neighboring nest and retain its garrison')
            elif not any(key.startswith('screen:') for key in choice['options']):
                raise AssertionError('Local nest defense must also offer a partial screen')
        elif cfg.get('endurance'):
            roles = {role for role, _ in result['host_ms']}
            for role in ('operation', 'tactic'):
                rows = raw['ledger'][role]
                if (role not in roles or len({r['n'] for r in rows}) < cfg['endurance']
                        or any(r['choice'] not in r['offered'] or not r['proof']
                               or r['event_ticks'] < r['request_ticks'] or r['request_ticks'] < 0 for r in rows)):
                    raise AssertionError(f'Missing verified live {role} decisions')
        elif cfg.get('joint'):
            if not any('joint:3:60' in row['offered'] for row in result['joint_offers']):
                raise AssertionError('No consumed, free model decision included the joint:3:60 option')
            if cfg.get('require_joint_combat') and not any(fought_on_all_fronts(row) for row in result['joint_offers']):
                raise AssertionError('No single free model order recorded all three 60-animal departures, 180 concurrent members, and hits at three separate objectives')
        else:
            if not {'operation','tactic'}.issubset({x['role'] for x in result['decisions']}):
                raise AssertionError('Model replies for both operational and tactical roles missing')
            if not any('applied_group' in x for x in result['decisions']) or not raw.get('injuries'):
                raise AssertionError('No verified paid group command or physical damage to its assigned objective')
            if cfg['large'] and raw.get('peak_front_size',0)<60:
                raise AssertionError('No model-selected, physically verified 60-animal front')
        if cfg.get('normal_damage') and not any(g['damage'] > 0 for g in raw.get('battle_ledger', {}).values()):
            raise AssertionError('No player structure damage attributed to a Director group at normal strength')
        if cfg.get('live_profile') and not raw.get('strategic_choices'):
            raise AssertionError('No strategic choice from the selected host profile was consumed by Factorio')
        result['result']='passed'
    except Exception as exc:
        result.update(result='failed', error=str(exc))
        raise
    finally:
        secret_file.unlink(missing_ok=True)
        write_json(folder/'result.json',dict(info, **result))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--zip', type=Path, required=True)
    parser.add_argument('--stage-only', action='store_true')
    parser.add_argument('--large', action='store_true', help='Three separated native nest networks and real 60-animal fronts')
    parser.add_argument('--nest-defense', action='store_true', help='Real Liquid choice and group damage after a repeated nest alarm')
    parser.add_argument('--neighbor-defense', action='store_true', help='Real Liquid choice, payment and group damage from a neighboring garrison when the attacked nest has zero units')
    parser.add_argument('--turret-fire', action='store_true', help='Real Laya choice after automatic gun fire on a native group')
    parser.add_argument('--joint-order', action='store_true',
                        help='Require the three-front option in a real consumed model menu, accepting any free model choice')
    parser.add_argument('--require-joint-combat', action='store_true',
                        help='Also require a freely chosen, funded 3x60 order with physical hits at each objective')
    parser.add_argument('--fortified-fronts', action='store_true',
                        help='Require free 3x60 combat with normal damage across three regions of walled radar stations')
    parser.add_argument('--combat-mods', type=Path, help='directory of verified Portal archives')
    parser.add_argument('--smart', type=Path, help='Include the pinned Smart Enemies ZIP with --combat-mods and verify ownership in the standard scene')
    parser.add_argument('--output', type=Path, default=ROOT/'out/engine-model', help='Parent directory for private QA runs')
    parser.add_argument('--factorio', type=Path)
    parser.add_argument('--host-exe', type=Path, help='Test the executable being shipped with an installed model cache')
    parser.add_argument('--installed-host', type=Path, default=ROOT/'out/Spieltest/Host',
                        help='Host installation containing active.json and the downloaded model bundle')
    parser.add_argument('--model-mode', choices=('dual', 'compact'), default='dual')
    parser.add_argument('--normal-damage', action='store_true', help='Use normal combat damage and destructible targets')
    parser.add_argument('--brain-profile', help='Run a synthetic map against this explicitly selected host profile')
    parser.add_argument('--profiles-file', type=Path, help='Local host profile registry (references to Windows Credential Manager)')
    parser.add_argument('--profile-timeout', type=int, choices=range(1,61), metavar='SECONDS',
                        help='Override the selected timeout in the private QA copy only')
    args=parser.parse_args()
    if args.fortified_fronts:
        args.require_joint_combat = args.normal_damage = True
    if sum((args.nest_defense,args.neighbor_defense,args.turret_fire,args.large or args.joint_order or args.require_joint_combat))>1:
        parser.error('Select one engine scene')
    if args.smart and (not args.combat_mods or args.nest_defense or args.neighbor_defense or args.turret_fire):
        parser.error('--smart requires --combat-mods and the standard engine scene')
    folder=args.output.resolve()/uuid4().hex[:12]
    folder.mkdir(parents=True)
    print(folder,flush=True)
    exe=args.factorio or Path((ROOT/'out/Spieltest/game-path.txt').read_text().strip())
    joint=args.joint_order or args.require_joint_combat
    if bool(args.brain_profile) != bool(args.profiles_file):
        parser.error('Supply both --brain-profile and --profiles-file')
    if args.profile_timeout and not args.brain_profile:
        parser.error('--profile-timeout requires a host profile')
    cfg=stage(folder,args.zip.resolve(),exe.resolve(),args.large or joint,joint,brain_profile=args.brain_profile,
              neighbor_defense=args.neighbor_defense, normal_damage=args.normal_damage,
              defer_profile=bool(args.brain_profile), fortified=args.fortified_fronts)
    cfg['model_mode'] = args.model_mode
    if args.brain_profile:
        selected = [p for p in json.loads(args.profiles_file.read_bytes()) if p.get('id') == args.brain_profile]
        if len(selected) != 1 or set(selected[0]) - {'id','baseUrl','model','vision','contextTokens','timeoutSeconds','credentialTarget'}:
            parser.error('Expected exactly one supported host profile')
        if args.profile_timeout:
            selected[0]['timeoutSeconds']=args.profile_timeout
        (folder/'host-data').mkdir()
        write_json(folder/'host-data/profiles.json', selected)
        cfg['live_profile'] = True
    if args.combat_mods:
        enable_combat_mods(folder,cfg,args.combat_mods,args.smart)
        cfg['smart_ownership']=bool(args.smart)
    if args.nest_defense or args.neighbor_defense or args.turret_fire:
        fixture='turret-fire.lua' if args.turret_fire else 'defense.lua'
        shutil.copy2(ROOT/'qa/engine-model'/fixture,folder/'world/mods/engine-model-scene_1.0.0/control.lua')
        cfg.update(nest_defense=args.nest_defense,neighbor_defense=args.neighbor_defense,turret_fire=args.turret_fire)
    cfg['require_joint_combat']=args.require_joint_combat
    write_json(folder/'run.json',cfg)
    if not args.stage_only:
        host_root=args.installed_host
        active=json.loads((host_root/'active.json').read_bytes())['Current']
        run(folder,cfg,(host_root/active['Directory']).resolve(),active['Device'],args.host_exe)
