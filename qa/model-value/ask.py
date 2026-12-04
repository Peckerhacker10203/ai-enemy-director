"""Ask Laya and d1 every menu in several option orders, as the host asks, and keep every answer.

Starts private loopback workers from the installed bundle, which it only reads. --lock names a directory that marks the
GPU as taken; it is held for one slice at a time, so another user of the GPU gets a turn."""
import argparse
from contextlib import ExitStack, contextmanager, nullcontext
from http.client import HTTPConnection
import itertools
import json
import os
from pathlib import Path
import random
import sys
import threading
import time

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from probe_models import MODELS, device_evidence, digest, worker
import judgement
import menus
import variants

NAME={"tactic":"laya","operation":"d1"}
SLICE,PAUSE=120,10


@contextmanager
def taken(lock):
    while True:
        try: lock.mkdir(); break
        except FileExistsError: time.sleep(3)
    owner=lock/"owner.txt"
    try:
        owner.write_text("model value study "+time.strftime("%F %T"),"utf8")
        yield
    finally:
        owner.unlink(missing_ok=True)
        lock.rmdir()


class Client:
    def __init__(self,port): self.port=port; self.connect()
    def connect(self): self.http=HTTPConnection("127.0.0.1",self.port,timeout=60)
    def ask(self,state,options,question):
        body=json.dumps({"state":state,"questions":{"next":{"type":"choice","instructions":question,"criteria":dict(options)}}},separators=(",",":"))
        start=time.perf_counter()
        self.http.request("POST","/v1/systemone",body,{"Content-Type":"application/json"})
        response=self.http.getresponse()
        raw=response.read()
        ms=(time.perf_counter()-start)*1000
        if response.status!=200: raise ConnectionError(f"HTTP {response.status}: {raw[:300]!r}")
        answer=json.loads(raw)
        return answer["answers"]["next"]["choice"],answer["answers"]["next"]["probabilities"],ms,answer["usage"]["input_tokens"]


def orders(ids,full):
    """Host order (sorted by id) first, its reverse, both turned by half, then with full every other one; at most 24."""
    host=sorted(ids)
    half=len(host)//2
    turned=host[half:]+host[:half]
    found=[]
    for order in (host,host[::-1],turned,turned[::-1]):
        if order not in found: found.append(order)
    if full:
        rest=[list(p) for p in itertools.permutations(host) if list(p) not in found]
        if len(found)+len(rest)>24: random.Random(7).shuffle(rest)
        found+=rest[:24-len(found)]
    return found


def jobs(rows):
    """(set, menu, state, options, question, option id by sent id, all orders)"""
    for variant in ["base"]+variants.VARIANTS:
        for n,row in enumerate(rows):
            if variant=="base" or row["kind"] in variants.QUESTION:
                yield (variant,n,*variants.apply(row,variant),variant=="base")
    for prefix in ("judge-","judgeq-"):
        for row,history,state,options,question in judgement.cases():
            if prefix=="judgeq-": question=variants.QUESTION.get(row["kind"],question)
            yield prefix+history,row["id"],state,options,question,{i:i for i,_ in options},True


@contextmanager
def models(bundle,device,logs,lock):
    with taken(lock) if lock else nullcontext(), ExitStack() as stack:
        clients={}
        for role,(filename,_) in MODELS.items():
            port,_=stack.enter_context(worker(bundle/"runtime/llama-server.exe",bundle/"weights"/filename,role,device,logs,1024))
            clients[role]=Client(port)
            for length in (1,6,18,36):
                clients[role].ask("The radar is reachable. "+"North is obstructed. "*length,
                    [("hold","Wait near the nest."),("radar","Attack the reachable observed radar.")],variants.TACTIC)
        yield clients


def together(work,clients):
    errors=[]
    def guard(role):
        try: clients[role].connect(); work(role)
        except Exception as error: errors.append(f"{role}: {error!r}")
    threads=[threading.Thread(target=guard,args=(role,)) for role in clients]
    for thread in threads: thread.start()
    for thread in threads: thread.join()
    if errors: raise RuntimeError("; ".join(errors))


def run(root,output,lock):
    active=json.loads((root/"active.json").read_text("utf-8-sig"))["Current"]
    bundle,device=root/active["Directory"],active["Device"]
    for filename,expected in MODELS.values():
        if digest(bundle/"weights"/filename)!=expected: raise ValueError(f"Unexpected GGUF: {filename}")
    output.mkdir(parents=True,exist_ok=True)
    rows,_=menus.make()
    (output/"menus.json").write_text(json.dumps(rows,indent=1,ensure_ascii=False),"utf8")
    todo=list(jobs(rows))
    distinct={json.dumps(job[2:4]):job for job in reversed(todo) if job[0]=="base"}
    result={"bundle":bundle.name,"device":device,"server_sha256":digest(bundle/"runtime/llama-server.exe"),
        "menus_sha256":digest(output/"menus.json"),"menus":len(rows),"asked":len(todo)}
    times=[]
    with models(bundle,device,output,lock) as clients:
        def timed(tag):
            def work(role):
                for _,n,state,options,question,_,_ in distinct.values():
                    _,_,ms,tokens=clients[role].ask(state,sorted(options),question)
                    times.append(dict(tag=tag,model=NAME[role],menu=n,ms=ms,tokens=tokens))
            return work
        for role in clients: together(timed("alone"),{role:clients[role]})
        together(timed("together"),clients)
    with open(output/"latency.jsonl","w",encoding="utf8") as out:
        for row in times: print(json.dumps(row),file=out)
    done={role:0 for role in MODELS}
    for role in MODELS: (output/f"answers-{NAME[role]}.jsonl").write_text("","utf8")
    while min(done.values())<len(todo):
        if lock: time.sleep(PAUSE)
        with models(bundle,device,output,lock) as clients:
            end=time.monotonic()+SLICE
            def work(role):
                with open(output/f"answers-{NAME[role]}.jsonl","a",encoding="utf8") as out:
                    while done[role]<len(todo) and time.monotonic()<end:
                        group,n,state,options,question,back,full=todo[done[role]]
                        labels=dict(options)
                        for k,order in enumerate(orders(list(labels),full)):
                            choice,p,ms,_=clients[role].ask(state,[(i,labels[i]) for i in order],question)
                            print(json.dumps(dict(set=group,menu=n,k=k,order=[back[i] for i in order],choice=back[choice],
                                p={back[i]:round(v,6) for i,v in p.items()},ms=round(ms,2))),file=out)
                        done[role]+=1
            together(work,clients)
        print("asked",{NAME[role]:n for role,n in done.items()},"of",len(todo),flush=True)
    result["workers"]={NAME[role]:device_evidence((output/f"{role}.log").read_text("utf8","replace").splitlines(),device) for role in MODELS}
    (output/"run.json").write_text(json.dumps(result,indent=1),"utf8")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=Path(os.environ.get("LOCALAPPDATA","."))/"FactorioEnemyDirector")
    parser.add_argument("--output",type=Path,default=Path("out/model-value"))
    parser.add_argument("--lock",type=Path)
    args=parser.parse_args()
    run(args.root.resolve(),args.output.resolve(),args.lock and args.lock.resolve())
