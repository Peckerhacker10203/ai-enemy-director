"""Compare policy-arena result.json files from one map and benchmark definition."""
import argparse
from collections import Counter
import json
from pathlib import Path
from statistics import median

from policy_layouts import FAMILIES, ROTATIONS, specification


def compare(files):
    entries=[json.loads(path.read_bytes()) for path in files]
    labels=set()
    fingerprints=set()
    balances=set()
    models=set()
    strategy={}
    rows=[]
    if not entries: raise ValueError('Expected at least one engine report')
    for log in entries:
        arena=log['arena']
        if log['create_exit'] or log['game_exit']: raise ValueError('Unclean engine run')
        if 'family' in log:
            expected=specification(log['family'],log['rotation'])
            if any(expected[k]!=log[k] for k in ('seed','split')) or expected['opening']!=arena['opening']:
                raise ValueError('Engine opening differs from its declared map, family or rotation')
        fingerprints.add((log['seed'],log['game'],log['archive_sha256'],log['scene_sha256'],
                          log.get('family'),log.get('rotation'),arena['start'],arena['duration'],
                          json.dumps(arena['opening'],sort_keys=True),json.dumps(arena.get('opening_hp',{}),sort_keys=True)))
        mode=log['mode']
        label=mode if mode!='brain' else 'brain ('+log['endpoint']+')'
        if label in labels: raise ValueError('Duplicate policy label in a paired comparison: '+label)
        labels.add(label)
        if mode=='brain': strategy[label]=log.get('strategy_config_sha256')
        if mode!='vanilla': balances.add(arena['credit_start'])
        if mode in ('dual','compact','brain'):
            if not log.get('host_sha256') or not log.get('device'):
                raise ValueError('Model comparison requires a host fingerprint and inference device')
            models.add((log['host_sha256'],log['device']))
        chosen=arena['choices'] or []
        if not isinstance(chosen,list): raise ValueError('Missing ordered choices')
        if any(row['chosen'] not in row['offered'] for row in chosen): raise ValueError('Unverified option selected')
        damage=arena.get('damage',{})
        opening=arena['opening']
        hp=arena.get('opening_hp',{})
        radar=sum(damage.get(key,0) for key in ('open','covered') if opening.get(key+'_name','radar')=='radar')
        total_hp=sum(hp.values())
        consumed=Counter(x['role'] for x in chosen)
        rows.append(dict(mode=label,consumed=dict(consumed),
                         planning_observed=bool(consumed['plan']) if mode=='brain' else None,
                         host_decisions=log.get('host_decisions'),paid_objective_hits=arena.get('paid_objective_hits'),
                         radar_hp=round(radar,2),exposed_hp=round(damage.get('open',0),2),
                         guarded_hp=round(damage.get('covered',0),2),
                         objective_hp_fraction=(damage.get('open',0)+damage.get('covered',0))/total_hp if total_hp else None,
                         turret_hp=round(damage.get('turret',0),2),wall_hp=round(damage.get('wall',0),2),
                         kills=arena.get('destroyed',{}),lost_of_24=arena['lost'],first_hit=arena.get('first_hit'),
                         paid_recruits=arena.get('committed'),paid_orders=arena.get('departures') if mode!='vanilla' else None,
                         ending_brain_status=arena.get('brain')))
    if len(fingerprints)!=1 or len(balances)>1 or len(models)>1:
        raise ValueError('Incomparable inputs, interval, host or opening balance')
    return dict(cohort=sorted(labels),map_seed=entries[0]['seed'],game=entries[0]['game'],
                family=entries[0].get('family'),rotation=entries[0].get('rotation'),split=entries[0].get('split'),
                model_host=next(iter(models),None),strategy_config=strategy,
                mod_sha256=entries[0]['archive_sha256'],scene_sha256=entries[0]['scene_sha256'],
                opening_credits=next(iter(balances),None),duration_ticks=entries[0]['arena']['duration'],rows=rows)


def held_out(files):
    """Only matched full cohorts across the preregistered held-out layouts contribute."""
    groups={}
    for file in files:
        record=json.loads(file.read_bytes())
        if record.get('split')!='holdout': raise ValueError('Expected held-out results only')
        groups.setdefault((record['family'],record['rotation']),[]).append(file)
    expected={(family,r) for family,fields in FAMILIES.items() if fields[0]=='holdout' for r in ROTATIONS}
    if groups.keys()!=expected: raise ValueError('Missing or extra held-out family/rotation')
    pairs=[compare(groups[key]) for key in sorted(groups)]
    labels=pairs[0]['cohort']
    if not {'vanilla','fixed','dual','compact'}<=set(labels) or not any(l.startswith('brain (') for l in labels):
        raise ValueError('Include vanilla, fixed, Compact, Dual and a named strategic endpoint on every map')
    for pair in pairs:
        if any(pair[key]!=pairs[0][key] for key in ('cohort','game','mod_sha256','scene_sha256','model_host','strategy_config',
                'opening_credits','duration_ticks')):
            raise ValueError('Mismatched cohort, host, engine, control settings or archive across rotations')
    summary={}
    for label in labels:
        if label=='dual': continue
        by_metric={'objective_hp_fraction':[],'lost_of_24':[]}
        for pair in pairs:
            results={r['mode']:r for r in pair['rows']}
            for key,values in by_metric.items():
                base,variant=results['dual'][key],results[label][key]
                if base is None or variant is None: raise ValueError('Missing observed outcome for '+key)
                values.append(variant-base)
        summary[label]={metric:dict(median=median(values),minimum=min(values),maximum=max(values),
                higher=sum(v>0 for v in values),equal=values.count(0),lower=sum(v<0 for v in values))
            for metric,values in by_metric.items()}
    return dict(pairs=pairs,paired_differences_from_dual=summary)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reports',nargs='+',type=Path)
    parser.add_argument('--output',type=Path)
    parser.add_argument('--held-out',action='store_true',help='Require every locked holdout rotation and the same policy arms')
    args=parser.parse_args()
    result=json.dumps((held_out if args.held_out else compare)(args.reports),indent=2)
    if args.output: args.output.write_text(result+'\n',encoding='utf-8')
    print(result)
