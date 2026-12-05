"""Run the existing gameplay assertions on Factorio 2.0.77, which predates --test-save.

Run under Linux/WSL with a Linux headless archive and a compatible, unmodified
Wube menu-simulation save. Each server, map, mod directory and log is isolated.
"""
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path, PureWindowsPath
import re
import shutil
import subprocess
import tarfile
import tempfile
import time
from uuid import uuid4
import zipfile

from engine_model_run import runtime_settings

ROOT = Path(__file__).resolve().parents[1]
VERSION = '2.0.77'
ARCHIVE_SHA256 = 'c4efc11529f74d37c96933e291e0db73fd9f5aa4738913d9301b24680b3e947f'
PRODUCT = 'factorio-enemy-director'
PLAYER_CASES = {'tech-progression', 'front-instruments', 'settings', 'diagnostics'}
MAX_TICKS = {'front-instruments': 3500, 'tech-progression': 1500}

# Factorio 2.0 has no test_arg or finish_test. Keep every scenario assertion,
# record a second native completion marker, and stop dispatch after the PASS.
PRELUDE = """local engine=script
local function guard(callback)
  return function(event)
    if storage.compat_finished then return end
    if not storage.compat_first_tick then
      storage.compat_first_tick=game.tick
      if game.is_multiplayer() then game.speed=32 end
    end
    callback(event)
  end
end
local script=setmetatable({
  test_arg=PHASE,
  on_event=function(events,callback,filters)
    engine.on_event(events,guard(callback),filters)
  end,
  on_nth_tick=function(interval,callback)
    engine.on_nth_tick(interval,guard(callback))
  end,
  finish_test=function(ok)
    assert(ok==true)
    storage.compat_finished=true
    log("COMPAT-2.0.77-FINISHED "..game.tick)
  end
},{__index=function(_,key) return engine[key] end})
"""


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2), encoding='utf-8')


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def client_package(series):
    info = json.loads((ROOT/'mod/info.json').read_bytes())
    if info['factorio_version'] != series:
        info.update(json.loads((ROOT/'packaging'/f'Factorio-{series}.json').read_bytes()))
    return ROOT/'out/publication'/info['version']/'portal'/f"{info['name']}_{info['version']}.zip"


def player_template(engine_root):
    relative = Path('data/base/menu-simulations/menu-simulation-mining-defense.zip')
    if (engine_root/relative).is_file():
        return engine_root/relative
    saved_path = ROOT/'out/Spieltest/game-path.txt'
    if saved_path.is_file():
        exe = PureWindowsPath(saved_path.read_text(encoding='utf-8-sig').strip())
        if exe.is_absolute() and len(exe.drive) == 2:
            install = Path('/mnt', exe.drive[0].lower(), *exe.parents[2].parts[1:])
            if (install/relative).is_file():
                return install/relative
    return None


def logged(command, log, timeout=180):
    with log.open('w') as out:
        result = subprocess.run(command, stdout=out, stderr=subprocess.STDOUT, timeout=timeout)
    if result.returncode:
        raise RuntimeError(f'Factorio exited {result.returncode} in {log.name}')
    return log.read_text(errors='replace')


def native_server(command, save, server_settings, log, wanted, checkpoint=None, console_on_start=None, seconds=180):
    with log.open('w') as out:
        process = subprocess.Popen([*command, '--start-server', save, '--server-settings', server_settings,
            '--bind', '127.0.0.1', '--port', '0'], stdin=subprocess.PIPE, stdout=out, stderr=subprocess.STDOUT,
            text=True)
        try:
            until = time.monotonic() + seconds
            while time.monotonic() < until:
                if process.poll() is not None:
                    raise RuntimeError(f'Server exited {process.returncode} in {log.name}')
                current_log = log.read_text(errors='replace')
                if console_on_start and 'Hosting game at' in current_log:
                    process.stdin.write(console_on_start + '\n')
                    process.stdin.flush()
                    console_on_start = None
                if (not checkpoint or checkpoint.is_file()) and wanted in current_log:
                    # The server saves before it ends, which takes its time on a megabase.
                    process.communicate('/quit\n', timeout=300)
                    if process.returncode:
                        raise RuntimeError(f'Server shutdown {process.returncode} in {log.name}')
                    return log.read_text(errors='replace')
                time.sleep(.12)
            raise TimeoutError(f'Server did not reach {wanted!r} in {log.name}')
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


def mod_list(folder, *, qa=None, active=True, dlc=False, pin=None):
    names = {'base':True, PRODUCT:active, 'space-age':dlc, 'quality':dlc, 'elevated-rails':dlc}
    if qa:
        names[qa] = active
    entries=[{'name':n, 'enabled':v} for n,v in names.items()]
    if pin:
        next(row for row in entries if row['name']==PRODUCT)['version']=pin
    write_json(folder/'mod-list.json', {'mods':entries})


# The modules a scenario keeps beside its control.lua.
def stage_scenario_modules(scenario, mod):
    for path in scenario.glob('*.lua'):
        if path.name not in ('control.lua', 'data.lua'):
            shutil.copyfile(path, mod/path.name)


def stage_scenario_prototypes(scenario, mods, qa_name, series):
    source = scenario / 'data.lua'
    if not source.is_file():
        return qa_name
    if qa_name is None:
        # Keep third-party test content outside the Director's own data stage.
        qa_name = PRODUCT+'-qa'
        fixture = mods/(qa_name+'_1.0.0')
        fixture.mkdir()
        write_json(fixture/'info.json', dict(name=qa_name, version='1.0.0', title='Scenario content',
            author='QA', factorio_version=series, dependencies=['base']))
    shutil.copyfile(source, mods/(qa_name+'_1.0.0')/'data.lua')
    return qa_name


def stage(root, work):
    data = root/'data'
    mods = work/'mods'
    mods.mkdir(parents=True)
    world = work/'write-data'
    (world/'saves').mkdir(parents=True)
    cfg = work/'config.ini'
    cfg.write_text(f'[path]\nread-data={data}\nwrite-data={world}\n')
    settings = json.loads((data/'server-settings.example.json').read_bytes())
    settings.update(name='Private compatibility QA', visibility={'public':False,'lan':False},
        require_user_verification=False, auto_pause=False, autosave_interval=0, non_blocking_saving=False)
    server = work/'server.json'
    write_json(server, settings)
    return [root/'bin/x64/factorio', '--config', cfg, '--mod-directory', mods], mods, world, server


def completion(log, case):
    if not re.search(r'(?m)Script @[^:\n]+:\d+: ENEMY-DIRECTOR-PASS '+re.escape(case)+r'\s*$', log):
        raise RuntimeError('Missing gameplay PASS marker')
    completed = re.findall(r'(?m)Script @[^:\n]+:\d+: COMPAT-2\.0\.77-FINISHED (\d+)\s*$', log)
    if len(completed)!=1:
        raise RuntimeError('Missing or repeated native finish marker')
    return int(completed[0])


# The mod a scenario leaves behind when it removes the game ZIP: only the scenario's removed.lua, which the caller writes to the control.lua returned.
def install_observer(mods, series):
    observer = mods/(PRODUCT+'-qa_1.0.0')
    observer.mkdir()
    write_json(observer/'info.json', dict(name=PRODUCT+'-qa', version='1.0.0', title='Removal observer',
        author='QA', factorio_version=series, dependencies=['base']))
    return observer/'control.lua'


# Unpacks the game ZIP into mods and makes its control require enemy-director-qa; returns the mod folder and the path the caller writes the scenario source to.
def install_in_mod(mods, package):
    with zipfile.ZipFile(package) as archive:
        archive.extractall(mods)
    mod = mods/package.stem
    with (mod/'control.lua').open('a') as product_control:
        product_control.write('\nrequire("enemy-director-qa")\n')
    return mod, mod/'enemy-director-qa.lua'


# The previous game ZIP a migration variant starts with: previousPackage names its series, such as "0.11", and true takes the first ZIP given.
def previous_zip(variant, packages):
    wanted = variant.get('previousPackage')
    if not wanted:
        return None
    prefix = PRODUCT+'_'+('' if wanted is True else wanted+'.')
    return next((package for package in packages or [] if package.name.startswith(prefix)), None)


def scenario(root, scratch, evidence, package, player_save, case, config, previous=None):
    variant = config['name']
    work = scratch/(case+'-'+variant)
    retained = work/'logs'
    retained.mkdir(parents=True)
    try:
        return run_phases(root,work,retained,package,player_save,case,config,previous)
    finally:
        shutil.copytree(retained,evidence/work.name,copy_function=shutil.copyfile)


def run_phases(root, work, retained, package, player_save, case, config, previous=None):
    variant=config['name']
    # A migration variant writes its checkpoints with the previous game ZIP
    # and loads them with this one, so on_configuration_changed runs.
    migrating = config.get('previousPackage')
    if migrating and not (config.get('inMod') and previous and len(config.get('phases',[])) > 1):
        raise RuntimeError('previousPackage needs an inMod variant with phases and --previous-package')
    command, mods, world, server = stage(root, work)
    external = not config.get('inMod')
    qa_name = PRODUCT+'-qa' if external else None
    if external:
        shutil.copyfile(package, mods/package.name)
        mod = mods/(qa_name+'_1.0.0')
        mod.mkdir()
        write_json(mod/'info.json', dict(name=qa_name, version='1.0.0', title='Gameplay QA',
            author='QA', factorio_version='2.0', dependencies=['base', PRODUCT+' = '+package.stem.split('_')[-1]]))
        control = mod/'control.lua'
    else:
        mod, control = install_in_mod(mods, previous if migrating else package)
    directory = ROOT/'qa/scenarios'/case
    if external:
        stage_scenario_modules(directory, mod)
    qa_name = stage_scenario_prototypes(directory, mods, qa_name, '2.0')
    source = (directory/'control.lua').read_text()
    if case not in PLAYER_CASES:
        # Fresh headless servers have no spectator. The removed player check
        # is a launch guard only. All gameplay assertions remain unchanged.
        source = source.replace('  if not game.get_player(1) then return end\n','')
        source = source.replace('not game.get_player(1) or ','')
        source = source.replace(' or not game.get_player(1) then return end',' then return end')
        # The original white-box fixtures emulate a model reply as UDP on 2.1.
        # Dispatch their identical serialized replies via the 2.0.77 dedicated
        # server's actual console-input gate. The separate model QA exercises RCON.
        for variable in ('session','bridge'):
            if variable+'.receive{' not in source:
                continue
            source = source.replace(variable+'.receive{','compat_model_reply{')
            origin='local '+variable+'=require("inference.map_session")'
            assert origin in source
            source=source.replace(origin,origin+'\nlocal function compat_model_reply(event)\n'
                +'  assert('+variable+'.console_input())\n  event.player_index=nil\n'
                +'  '+variable+'.receive(event,true)\nend')
    check_module = mod/'enemy-director-qa-phase.lua'
    check_module.write_text('return false\n')
    (mods/'mod-settings.dat').write_bytes(runtime_settings(VERSION, config.get('runtimeGlobalSettings', {}), config.get('startupSettings')))
    space_age = bool(config.get('spaceAge'))
    mod_list(mods, qa=qa_name, active=not config.get('createWithoutMod'), dlc=space_age)
    initial = world/'saves'/'initial.zip'
    player_case = case in PLAYER_CASES
    if player_case:
        shutil.copyfile(player_save,initial)
    else:
        control.write_text(PRELUDE.replace('PHASE', json.dumps(variant))+source)
        logged([*command,'--create',initial,'--map-gen-seed','104729'], retained/'create.log')
    if config.get('createWithoutMod'):
        mod_list(mods, qa=qa_name, dlc=space_age)
    phases = config.get('phases',[variant])
    result = []
    for index, phase in enumerate(phases):
        control.write_text(PRELUDE.replace('PHASE', json.dumps(phase))+source)
        log_file = retained/(phase+'.log')
        if player_case and not phase.endswith('reload'):
            content = logged([*command,'--benchmark',initial,'--benchmark-ticks',str(MAX_TICKS.get(case, 200)),
                '--benchmark-runs','1'], log_file)
        else:
            content = native_server(command, initial, server, log_file, 'COMPAT-2.0.77-FINISHED ',
                seconds=config.get('seconds', 180))
        result.append({'phase':phase, 'tick':completion(content,case)})
        if index+1<len(phases):
            next_save = world/'saves'/('qa-'+phase+'.zip')
            initial = world/'saves'/'initial-checkpoint.zip'
            mod_list(mods, qa=qa_name, active=not config.get('createWithoutMod'), dlc=space_age)
            logged([*command,'--create',initial,'--map-gen-seed','104729'], retained/'create-checkpoint.log')
            mod_list(mods, qa=qa_name, dlc=space_age)
            check_module.write_text('return '+json.dumps(phase)+'\n')
            native_server(command, initial, server, retained/('checkpoint-'+phase+'.log'), 'Saving finished', next_save)
            # This checkpoint has no player, so use the scenario's own headless
            # phase gate. Its reload assertions compare against the persisted state.
            if migrating and index+2 == len(phases):
                shutil.rmtree(mod)
                mod, control = install_in_mod(mods, package)
                check_module = mod/'enemy-director-qa-phase.lua'
            if config.get('removesProduct') and index+2 == len(phases):
                shutil.rmtree(mod)
                control = install_observer(mods, '2.0')
                source = (directory/'removed.lua').read_text()
                check_module = control.with_name('enemy-director-qa-phase.lua')
                mod_list(mods, qa=PRODUCT+'-qa', dlc=space_age)
            check_module.write_text('return '+json.dumps(phases[index+1])+'\n')
            initial = next_save
    for exported in (world/'script-output').glob('*.json'):
        shutil.copyfile(exported, retained/exported.name)
    return dict(case=case, variant=variant, harness='player-benchmark' if player_case else 'private-server', phases=result)


def combined_zip_test(root, scratch, evidence, package, next_package, dlc, mode):
    tag = mode+('-space-age' if dlc else '-base')
    command, mods, world, _ = stage(root,scratch/tag)
    for path in ((package,) if mode=='single' else (package, next_package)):
        shutil.copyfile(path,mods/path.name)
    mod_list(mods,dlc=dlc,pin=package.stem.split('_')[-1] if mode=='pinned' else None)
    log_path=evidence/(tag+'.log')
    try:
        log = logged([*command,'--create',world/'saves/created.zip','--map-gen-seed','104729'],log_path)
    except RuntimeError:
        log=log_path.read_text(errors='replace')
        if mode=='unpinned' and 'Incompatible Factorio version (current: 2.0, required: 2.1)' in log:
            return dict(case=tag,variant=tag,outcome='engine-rejected-newer-edition')
        raise
    if 'Loading mod '+PRODUCT+' '+package.stem.split('_')[-1]+' ' not in log:
        raise RuntimeError('Mod resolution did not select the 2.0 edition')
    if dlc and 'Loading mod space-age 2.0.77' not in log:
        raise RuntimeError('Space Age was not loaded')
    return dict(case=tag, variant=tag, outcome='loaded-compatible-edition')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--engine',type=Path,default=ROOT/'out/factorio-headless_linux_2.0.77.tar.xz')
    parser.add_argument('--package',type=Path,default=client_package('2.0'))
    parser.add_argument('--previous-package',type=Path,action='append',default=[],
                        help='A previous 2.0 game ZIP that writes the checkpoints of migration variants; repeat for each series they name')
    archived = client_package('2.1')
    parser.add_argument('--next-package',type=Path,default=archived if archived.is_file() else None,
                        help='Optional archived 2.1 game ZIP for cross-edition resolution checks')
    parser.add_argument('--player-save',type=Path,
                        help='The menu-simulation-mining-defense.zip from a licensed Factorio 2.0.77 installation')
    cases=sorted(path.name for path in (ROOT/'qa/scenarios').iterdir() if path.is_dir())
    parser.add_argument('--case',action='append',choices=[*cases,'unpinned'],help='Limit to a scenario or edition resolution')
    parser.add_argument('--jobs',type=int,default=3)
    parser.add_argument('--output',type=Path,default=ROOT/'out/compat20-gameplay',
                        help='Directory that receives one evidence folder per run')
    args = parser.parse_args()
    if args.case and 'unpinned' in args.case and not args.next_package:
        parser.error('--case unpinned requires --next-package')
    for directory in sorted((ROOT/'qa/scenarios').iterdir()):
        config=directory/'run.json'
        if (args.case and directory.name not in args.case) or not config.is_file():
            continue
        for variant in json.loads(config.read_bytes()):
            if variant.get('previousPackage') and not previous_zip(variant, args.previous_package):
                parser.error(f"{directory.name}/{variant['name']} requires --previous-package: {variant['previousPackage']}")
    evidence = args.output.resolve()/uuid4().hex
    evidence.mkdir(parents=True)
    print(evidence,flush=True)
    snapshot = dict(engine_version=VERSION, archive_sha256=digest(args.engine), results=[], failures=[])
    if snapshot['archive_sha256']!=ARCHIVE_SHA256:
        raise ValueError('Unexpected official 2.0.77 archive hash')
    with tempfile.TemporaryDirectory(prefix='fed-gameplay20-') as temp:
        scratch = Path(temp)
        # Every variant installs the same bytes: the game ZIPs are copied once,
        # under their own names, before any variant starts.
        package = scratch/args.package.name
        shutil.copyfile(args.package, package)
        snapshot['package_sha256'] = digest(package)
        previous = [scratch/'previous'/path.name for path in args.previous_package]
        (scratch/'previous').mkdir()
        for path, copied in zip(args.previous_package, previous):
            shutil.copyfile(path, copied)
        next_package = None
        if args.next_package:
            next_package = scratch/'next'/args.next_package.name
            next_package.parent.mkdir()
            shutil.copyfile(args.next_package, next_package)
        snapshot['next_package_sha256'] = digest(next_package) if next_package else None
        with tarfile.open(args.engine) as archive:
            archive.extractall(scratch, filter='data')
        root=scratch/'factorio'
        player_save = args.player_save or player_template(root)
        if (not args.case or PLAYER_CASES.intersection(args.case)) and not (player_save and player_save.is_file()):
            parser.error('Pass --player-save from your Factorio installation to run scenarios that require a player')
        snapshot['player_fixture'] = player_save.name if player_save else None
        snapshot['engine']=subprocess.check_output([root/'bin/x64/factorio','--version'],text=True).splitlines()[0]
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
            pending={}
            if not args.case or 'unpinned' in args.case:
                for dlc in (False,True):
                    for mode in (('single','unpinned','pinned') if next_package else ('single',)):
                        future=pool.submit(combined_zip_test,root,scratch,evidence,package,next_package,dlc,mode)
                        pending[future]=mode+'-'+('space-age' if dlc else 'base')
            for directory in sorted((ROOT/'qa/scenarios').iterdir()):
                if not directory.is_dir() or args.case and directory.name not in args.case:
                    continue
                config=directory/'run.json'
                variants=json.loads(config.read_bytes()) if config.exists() else [dict(name=directory.name)]
                for variant in variants:
                    future=pool.submit(scenario,root,scratch,evidence,package,player_save,directory.name,variant,
                        previous_zip(variant,previous))
                    pending[future]=directory.name+'/'+variant['name']
            for future in concurrent.futures.as_completed(pending):
                try:
                    snapshot['results'].append(future.result())
                    print('PASS',pending[future],flush=True)
                except Exception as error:
                    snapshot['failures'].append(dict(case=pending[future],error=str(error)))
                    print('FAIL',pending[future],error,flush=True)
                write_json(evidence/'result.json',snapshot)
    return int(bool(snapshot['failures']))


if __name__=='__main__':
    raise SystemExit(main())
