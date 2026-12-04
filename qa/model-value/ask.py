"""Ask d1 every menu in several option orders, as the host asks, and keep every answer.

Starts a private loopback worker from the installed bundle, which it only reads. --lock names a directory that marks the
GPU as taken; it is held for one slice at a time, so another user of the GPU gets a turn."""
import argparse
from contextlib import contextmanager, nullcontext
from http.client import HTTPConnection
import itertools
import json
import os
from pathlib import Path
import random
import sys
import time

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from probe_models import MODELS, device_evidence, digest, worker
import judgement
import menus

ROLE="operation"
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
    def __init__(self,port): self.http=HTTPConnection("127.0.0.1",port,timeout=60)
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


def orders(ids):
    """Host order (sorted by id) first, its reverse, both turned by half, then every other one; at most 24."""
    host=sorted(ids)
    half=len(host)//2
    turned=host[half:]+host[:half]
    found=[]
    for order in (host,host[::-1],turned,turned[::-1]):
        if order not in found: found.append(order)
    rest=[list(p) for p in itertools.permutations(host) if list(p) not in found]
    if len(found)+len(rest)>24: random.Random(7).shuffle(rest)
    return found+rest[:24-len(found)]


def jobs(rows):
    """(set, menu, state, options, question)"""
    question=menus.questions()
    for n,row in enumerate(rows):
        yield "base",n,row["state"],[(o["id"],o["label"]) for o in row["options"]],question[row["kind"]]
    for row,history,state,options in judgement.cases():
        yield "judge-"+history,row["id"],state,options,question[row["kind"]]


@contextmanager
def model(bundle,device,logs,lock,warm):
    with taken(lock) if lock else nullcontext():
        with worker(bundle/"runtime/llama-server.exe",bundle/"weights"/MODELS[ROLE][0],ROLE,device,logs,1024) as (port,_):
            client=Client(port)
            for length in (1,6,18,36):
                client.ask("The radar is reachable. "+"North is obstructed. "*length,
                    [("hold","Wait near the nest."),("radar","Attack the reachable observed radar.")],warm)
            yield client


def run(root,output,lock):
    active=json.loads((root/"active.json").read_text("utf-8-sig"))["Current"]
    bundle,device=root/active["Directory"],active["Device"]
    filename,expected=MODELS[ROLE]
    if digest(bundle/"weights"/filename)!=expected: raise ValueError(f"Unexpected GGUF: {filename}")
    output.mkdir(parents=True,exist_ok=True)
    rows,_=menus.make()
    (output/"menus.json").write_text(json.dumps(rows,indent=1,ensure_ascii=False),"utf8")
    todo=list(jobs(rows))
    result={"bundle":bundle.name,"device":device,"server_sha256":digest(bundle/"runtime/llama-server.exe"),
        "menus_sha256":digest(output/"menus.json"),"menus":len(rows),"asked":len(todo),"questions":menus.questions()}
    done=0
    with open(output/"answers-d1.jsonl","w",encoding="utf8") as out:
        while done<len(todo):
            if lock and done: time.sleep(PAUSE)
            with model(bundle,device,output,lock,menus.questions()["battle"]) as client:
                end=time.monotonic()+SLICE
                while done<len(todo) and time.monotonic()<end:
                    group,n,state,options,question=todo[done]
                    labels=dict(options)
                    for k,order in enumerate(orders(labels)):
                        choice,p,ms,tokens=client.ask(state,[(i,labels[i]) for i in order],question)
                        print(json.dumps(dict(set=group,menu=n,k=k,order=order,choice=choice,p={i:round(v,6) for i,v in p.items()},
                            ms=round(ms,2),tokens=tokens)),file=out)
                    done+=1
            print("asked",done,"of",len(todo),flush=True)
    result["worker"]=device_evidence((output/f"{ROLE}.log").read_text("utf8","replace").splitlines(),device)
    (output/"run.json").write_text(json.dumps(result,indent=1),"utf8")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=Path(os.environ.get("LOCALAPPDATA","."))/"FactorioEnemyDirector")
    parser.add_argument("--output",type=Path,default=Path("out/model-value"))
    parser.add_argument("--lock",type=Path)
    args=parser.parse_args()
    run(args.root.resolve(),args.output.resolve(),args.lock and args.lock.resolve())
