"""Compare policy-arena result.json files from one map and benchmark definition."""
import argparse
from collections import Counter
import json
from pathlib import Path


def compare(files):
    entries=[json.loads(path.read_bytes()) for path in files]
    labels=set()
    fingerprints=set()
    balances=set()
    models=set()
    rows=[]
    for log in entries:
        arena=log['arena']
        if log['create_exit'] or log['game_exit']: raise ValueError('Unclean engine run')
        fingerprints.add((log['seed'],log['game'],log['archive_sha256'],log['scene_sha256'],
                          arena['start'],arena['duration'],json.dumps(arena['opening'],sort_keys=True)))
        mode=log['mode']
        label=mode if mode!='brain' else 'brain ('+log['endpoint']+')'
        if label in labels: raise ValueError('Duplicate policy label in a paired comparison: '+label)
        labels.add(label)
        if mode!='vanilla': balances.add(arena['credit_start'])
        if 'host_sha256' in log: models.add((log['host_sha256'],log['device']))
        chosen=arena['choices'] or []
        if not isinstance(chosen,list): raise ValueError('Missing ordered choices')
        if any(row['chosen'] not in row['offered'] for row in chosen): raise ValueError('Unverified option selected')
        # Exactly one placed gun and two placed radars. Keep structure damage
        # separate from radar damage so priorities can be compared directly.
        damage=arena.get('damage',{})
        rows.append(dict(mode=label,consumed=dict(Counter(x['role'] for x in chosen)),
                         radar_hp=round(damage.get('open',0)+damage.get('covered',0),2),
                         turret_hp=round(damage.get('turret',0),2),wall_hp=round(damage.get('wall',0),2),
                         kills=arena.get('destroyed',{}),lost_of_24=arena['lost'],first_hit=arena.get('first_hit'),
                         paid_recruits=arena.get('committed'),paid_orders=arena.get('departures') if mode!='vanilla' else None,
                         ending_brain_status=arena.get('brain')))
    if len(fingerprints)!=1 or len(balances)>1 or len(models)>1:
        raise ValueError('Incomparable inputs, interval, host or opening balance')
    return dict(cohort=sorted(labels),map_seed=entries[0]['seed'],game=entries[0]['game'],
                mod_sha256=entries[0]['archive_sha256'],scene_sha256=entries[0]['scene_sha256'],
                opening_credits=next(iter(balances),None),duration_ticks=entries[0]['arena']['duration'],rows=rows)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reports',nargs='+',type=Path)
    parser.add_argument('--output',type=Path)
    args=parser.parse_args()
    result=json.dumps(compare(args.reports),indent=2)
    if args.output: args.output.write_text(result+'\n',encoding='utf-8')
    print(result)
