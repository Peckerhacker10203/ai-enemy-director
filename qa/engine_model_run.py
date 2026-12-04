"""Exercise the production ZIP, Windows host and CUDA workers in a private headless save.

To replay the combined integration check on Windows with an installed model cache:
python qa/engine_model_run.py --factorio FACTORIO_EXE --zip GAME_ZIP --host-exe HOST_DLL
    --installed-host MODEL_INSTALL --output PRIVATE_QA_DIRECTORY
Run the command on one line. Set DIRECTOR_TEST_DOTNET if the host needs a private .NET runtime.
"""
import argparse
from contextlib import ExitStack
import hashlib
import json
from pathlib import Path
import re
import secrets
import shutil
import socket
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


def runtime_settings(version, overrides, startup=None):
    def encode(value):
        if isinstance(value, bool):
            return b'\1\0' + bytes([value])
        if isinstance(value, int):
            return b'\2\0' + struct.pack('<d', value)
        return b'\3\0' + prop_string(value)
    def group(values):
        return prop_dict({k: prop_dict({'value': encode(v)}) for k, v in values.items()})
    major, minor, patch = map(int, version.split('.'))
    return struct.pack('<4H?', major, minor, patch, 0, False) + prop_dict(
        {'startup': group(startup or {}), 'runtime-global': group(overrides), 'runtime-per-user': prop_dict({})})


def stage(folder, archive, exe, large=False, joint=False, ports=None, neighbor_defense=False,
          normal_damage=False, fortified=False):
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
    for name in ('control.lua', 'active-mods.lua'):
        shutil.copy2(ROOT / 'qa/engine-model' / name, scene / name)
    version = json.loads((data / 'base/info.json').read_bytes())['version']
    console_reply = tuple(map(int,version.split('.'))) < (2,1,25)
    (scene / 'qa-config.lua').write_text(
        f'return {{port={host_port}, large={str(large).lower()}, joint={str(joint).lower()}, '
        f'console_reply={str(console_reply).lower()}, '
        f'neighbor_defense={str(neighbor_defense).lower()}, normal_damage={str(normal_damage).lower()}, '
        f'fortified={str(fortified).lower()}}}\n', encoding='ascii')
    write_json(scene / 'info.json', dict(name='engine-model-scene', version='1.0.0',
        title='Private model measurement', author='QA', factorio_version=version.rsplit('.',1)[0],
        dependencies=['base = '+version, 'factorio-enemy-director >= 0.4.0']))
    disabled = [name for name in ('space-age','quality','elevated-rails','recycler') if (data/name).is_dir()]
    write_json(mods / 'mod-list.json', {'mods': [dict(name=n, enabled=n not in disabled)
        for n in ('base', 'factorio-enemy-director', 'engine-model-scene', *disabled)]})
    settings = {'fed-host-port': host_port, 'fed-game-port': game_port, 'fed-reference-mode': False,
        'fed-difficulty': 'nightmare', 'fed-dynamic-pauses': False, 'fed-wave-income': 20}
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
        large=large, joint=joint, console_reply=console_reply, normal_damage=normal_damage, fortified=fortified)
    write_json(folder/'run.json', config)
    return config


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
    return dict(scene=raw, decisions=comparisons, joint_offers=joint_evidence(comparisons, raw), gpu=gpu, host_ms=host_ms)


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
        # The private console carries the 2.0 host's replies.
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
                    timeout = time.monotonic()+(290 if cfg['large'] else 170)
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
        with zipfile.ZipFile(save) as checkpoint:
            if checkpoint.testzip():
                raise AssertionError('Final private proof save has a corrupt entry')
        info['save_sha256']=hashlib.sha256(save.read_bytes()).hexdigest()
        if info.get('game_exit') != 0 or not result['gpu']:
            raise AssertionError('Clean engine exit or GPU confirmation of the model missing')
        if cfg.get('nest_defense') or cfg.get('neighbor_defense'):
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
    parser.add_argument('--nest-defense', action='store_true', help='Real model choice and group damage after a repeated nest alarm')
    parser.add_argument('--neighbor-defense', action='store_true', help='Real model choice, payment and group damage from a neighboring garrison when the attacked nest has zero units')
    parser.add_argument('--joint-order', action='store_true',
                        help='Require the three-front option in a real consumed model menu, accepting any free model choice')
    parser.add_argument('--require-joint-combat', action='store_true',
                        help='Also require a freely chosen, funded 3x60 order with physical hits at each objective')
    parser.add_argument('--fortified-fronts', action='store_true',
                        help='Require free 3x60 combat with normal damage across three regions of walled radar stations')
    parser.add_argument('--output', type=Path, default=ROOT/'out/engine-model', help='Parent directory for private QA runs')
    parser.add_argument('--factorio', type=Path)
    parser.add_argument('--host-exe', type=Path, help='Test the executable being shipped with an installed model cache')
    parser.add_argument('--installed-host', type=Path, default=ROOT/'out/Spieltest/Host',
                        help='Host installation containing active.json and the downloaded model bundle')
    parser.add_argument('--normal-damage', action='store_true', help='Use normal combat damage and destructible targets')
    args=parser.parse_args()
    if args.fortified_fronts:
        args.require_joint_combat = args.normal_damage = True
    if sum((args.nest_defense,args.neighbor_defense,args.large or args.joint_order or args.require_joint_combat))>1:
        parser.error('Select one engine scene')
    folder=args.output.resolve()/uuid4().hex[:12]
    folder.mkdir(parents=True)
    print(folder,flush=True)
    exe=args.factorio or Path((ROOT/'out/Spieltest/game-path.txt').read_text().strip())
    joint=args.joint_order or args.require_joint_combat
    cfg=stage(folder,args.zip.resolve(),exe.resolve(),args.large or joint,joint,
              neighbor_defense=args.neighbor_defense, normal_damage=args.normal_damage, fortified=args.fortified_fronts)
    if args.nest_defense or args.neighbor_defense:
        shutil.copy2(ROOT/'qa/engine-model/defense.lua',folder/'world/mods/engine-model-scene_1.0.0/control.lua')
        cfg.update(nest_defense=args.nest_defense,neighbor_defense=args.neighbor_defense)
    cfg['require_joint_combat']=args.require_joint_combat
    write_json(folder/'run.json',cfg)
    if not args.stage_only:
        host_root=args.installed_host
        active=json.loads((host_root/'active.json').read_bytes())['Current']
        run(folder,cfg,(host_root/active['Directory']).resolve(),active['Device'],args.host_exe)
