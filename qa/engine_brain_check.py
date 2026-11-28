"""Run the release game and both local decision models with a controlled private Mother Brain endpoint."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import re
from pathlib import Path
import threading
from uuid import uuid4

from engine_model_run import run, stage
from live_model_game import LOOPBACK, ROOT, write_json


class Planner(BaseHTTPRequestHandler):
    def do_POST(self):
        assert self.path == '/v1/chat/completions'
        size = int(self.headers['Content-Length'])
        assert 0 < size <= 32768
        request = json.loads(self.rfile.read(size))
        content = request['messages'][1]['content']
        prompt = content[0]['text'] if isinstance(content,list) else content
        decision, _ = json.JSONDecoder().raw_decode(prompt)
        options = [row['id'] for row in decision['allowed']]
        review = 'After-action review.' in decision['situation']
        chosen = 'reserve' if 'reserve' in options else options[0]
        if self.server.directive=='focus':
            chosen=next((o for o in options if o.startswith('focus:')),chosen)
        self.server.history.append(dict(options=options, chosen=chosen, review=review,
            situation=decision['situation'], sector=decision['sector'], image=isinstance(content,list)
            and any(item.get('type')=='image_url' for item in content)))
        payload = json.dumps({'choices':[{'message':{'content':json.dumps({'id':chosen})}}]}).encode()
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *_):
        pass


def verify(archive, host_exe=None, factorio=None, installed_host=None, directive='focus'):
    folder = ROOT / 'out/engine-brain' / uuid4().hex[:12]
    folder.mkdir(parents=True)
    print(folder,flush=True)
    exe = factorio or Path((ROOT / 'out/Spieltest/game-path.txt').read_text().strip())
    alias = 'qa-planner'
    cfg = stage(folder, archive.resolve(), exe, brain_profile=alias, defer_profile=True, normal_damage=True,
                shared_sector=directive=='focus')
    host = installed_host or ROOT / 'out/Spieltest/Host'
    active = json.loads((host/'active.json').read_bytes())['Current']
    private = folder / 'host-data'
    private.mkdir()
    with ThreadingHTTPServer((LOOPBACK,0),Planner) as http:
        http.history=[]
        http.directive=directive
        write_json(private/'profiles.json',[dict(id=alias,baseUrl=f'http://{LOOPBACK}:{http.server_port}/v1',
            model='controlled-planner',vision=True,contextTokens=8192,timeoutSeconds=5)])
        thread=threading.Thread(target=http.serve_forever,daemon=True)
        thread.start()
        try:
            run(folder,cfg,(host/active['Directory']).resolve(),active['Device'],host_exe)
        finally:
            http.shutdown()
            thread.join()
            write_json(folder/'endpoint.json',http.history)
    result=json.loads((folder/'result.json').read_bytes())
    plans=[q for q in http.history if 'pressure' in q['options'] and not q['review']]
    taken=[row for row in result['scene'].get('strategic_choices',[]) if row['chosen'] in row['options']
           and any(q['chosen']==row['chosen'] for q in plans) and row['tick']>=row['observed']]
    assert plans and all(re.search(r'\bBudget [1-9]\d*\b',q['situation']) for q in plans), 'No resource-backed plan reached HTTP'
    assert any(q['image'] for q in plans), 'No observed sector image reached HTTP'
    assert taken, 'Game did not consume the returned plan'
    if directive=='focus':
        assert any(row['plan'].startswith('focus:') and row['aligned'] and row['first_hit'] for row in result['strategic_links']), (
            'No paid group hit its nominated focus target; see result.json for overrides')
    else:
        assert any(w['samples']>=2 and w['minimum_observed_bank']>=w['floor'] and (w['constraints'] or w['capped_offers']) and
                   all(d['paid']<=6 for d in w['departures']) for w in result.get('reserve_windows',[])), (
            'No funded reserve observed over multiple native ticks')
    write_json(folder/'brain-result.json',dict(result='passed',plans=len(plans),consumed=len(taken),
        reviews=sum(q['review'] for q in http.history),archive_sha256=cfg['archive_sha256'],host_sha256=result['host_sha256'],
        first=taken[0]['tick'],linked_missions=result['strategic_links'],reserve_windows=result.get('reserve_windows',[])))
    print((folder/'brain-result.json').read_text())


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--zip',type=Path,required=True)
    parser.add_argument('--host-exe',type=Path)
    parser.add_argument('--factorio',type=Path)
    parser.add_argument('--installed-host',type=Path)
    parser.add_argument('--directive',choices=('focus','reserve'),default='focus')
    args=parser.parse_args()
    verify(args.zip,args.host_exe,args.factorio,args.installed_host,args.directive)
