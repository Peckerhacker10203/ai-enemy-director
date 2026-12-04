"""Print the figures of a run of ask.py: agreement, orders, pairs, margins, improvements, judgement and latency."""
import collections
import json
from pathlib import Path
import random
import re
import statistics as st
import sys

import judgement
from variants import VARIANTS

sys.stdout.reconfigure(encoding="utf8")
OUT=Path(sys.argv[1] if len(sys.argv)>1 else "out/model-value")
KINDS=["wave","mix","plan","breach","fire","alarm","battle","convoy","draft"]; MODELS=["laya","d1"]
R=json.load(open(OUT/"menus.json",encoding="utf8")); J=judgement.rows
A={m:collections.defaultdict(list) for m in MODELS}
for m in MODELS:
    for l in open(OUT/f"answers-{m}.jsonl",encoding="utf8"):
        a=json.loads(l); A[m][a["set"],a["menu"]].append(a)
mean=lambda x:sum(x)/len(x) if x else float("nan")
pc=lambda x:"  -" if x!=x else f"{100*x:3.0f}"
def vote(L): return max(L[0]["p"],key=lambda i:(mean([a["p"][i] for a in L]),i))
def margin(a): p=sorted(a["p"].values(),reverse=True); return p[0]-p[1]
def boot(rows,f,n=2000):
    g=collections.defaultdict(list)
    for r in rows: g[r["pair"]].append(f(r))
    g=list(g.values()); rnd=random.Random(1); v=[]
    for _ in range(n):
        s=[x for _ in g for x in g[rnd.randrange(len(g))]]; v.append(mean(s))
    v.sort(); return v[int(.025*n)],v[int(.975*n)]
for n,r in enumerate(R): r["n"]=n
def clear(k):
    seen=set(); o=[]
    for r in R:
        key=json.dumps([r["state"],r["options"]])
        if r["kind"]==k and r["ref"] and key not in seen: seen.add(key); o.append(r)
    return o
print("== agreement with the reference, % (host order | mean of all orders | vote2 | vote4 | vote all)")
for k in KINDS:
    C=clear(k); rand=mean([len(r["ref"])/len(r["options"]) for r in C]); dft=mean([r["default"] in r["ref"] for r in C])
    print(f"{k:7s} n={len(C):3d} random {pc(rand)} default {pc(dft)} first-by-id {pc(mean([sorted(o['id'] for o in r['options'])[0] in r['ref'] for r in C]))}")
    for m in MODELS:
        g=lambda r:A[m]["base",r["n"]]
        host=mean([g(r)[0]["choice"] in r["ref"] for r in C]); allo=mean([mean([a["choice"] in r["ref"] for a in g(r)]) for r in C])
        v2=mean([vote(g(r)[:2]) in r["ref"] for r in C]); v4=mean([vote(g(r)[:4]) in r["ref"] for r in C]); va=mean([vote(g(r)) in r["ref"] for r in C])
        lo,hi=boot(C,lambda r:(g(r)[0]["choice"] in r["ref"])-(r["default"] in r["ref"]))
        lo2,hi2=boot(C,lambda r:(g(r)[0]["choice"] in r["ref"])-len(r["ref"])/len(r["options"]))
        good=[r for r in C if r["default"] in r["ref"]]; bad=[r for r in C if r["default"] not in r["ref"]]
        print(f"   {m:5s} host {pc(host)} | {pc(allo)} | v2 {pc(v2)} | v4 {pc(v4)} | all {pc(va)}   minus default {100*(host-dft):+4.0f} [{100*lo:+.0f},{100*hi:+.0f}] minus random {100*(host-rand):+4.0f} [{100*lo2:+.0f},{100*hi2:+.0f}]   right where default right {pc(mean([g(r)[0]['choice'] in r['ref'] for r in good]))} (n={len(good)}), where default wrong {pc(mean([g(r)[0]['choice'] in r['ref'] for r in bad]))} (n={len(bad)})")
print("\n== order sensitivity: answer changed, %; share of picks on the first / last place over all orders (chance = 100/n)")
for k in KINDS+["ALL"]:
    for m in MODELS:
        C=[r for r in R if (k=="ALL" or r["kind"]==k)]
        g=lambda r:A[m]["base",r["n"]]
        rev=mean([g(r)[0]["choice"]!=g(r)[1]["choice"] for r in C]); anyo=mean([len({a["choice"] for a in g(r)})>1 for r in C])
        f=mean([mean([a["order"][0]==a["choice"] for a in g(r)]) for r in C]); l=mean([mean([a["order"][-1]==a["choice"] for a in g(r)]) for r in C]); ch=mean([1/len(r["options"]) for r in C])
        T=[r for r in C if r["tie"]]; t=mean([g(r)[0]["choice"]!=g(r)[1]["choice"] for r in T])
        print(f"{k:7s} {m:5s} n={len(C):3d} reversed {pc(rev)}  any order {pc(anyo)}  first {pc(f)} last {pc(l)} chance {pc(ch)}  ties reversed {pc(t)} (n={len(T)})")
print("\n== pairs, host order: flip pairs followed (both right) | answer follows partly (choice changes) | default follows || same pairs: answer kept; vote4 in brackets")
P=collections.defaultdict(dict)
for r in R: P[r["pair"]][r["side"]]=r
P={k:p for k,p in P.items() if "a" in p}
opt=lambda i:i.replace("1288","907")
for k in KINDS:
    F=[p for p in P.values() if p["a"]["kind"]==k and p["a"]["type"]=="flip" and "b" in p]; S=[p for p in P.values() if p["a"]["kind"]==k and p["a"]["type"]=="same" and "b" in p]
    s=f"{k:7s} flips {len(F):2d} default {pc(mean([all(p[x]['default'] in p[x]['ref'] for x in 'ab') for p in F]))}"
    for m in MODELS:
        c=lambda r:A[m]["base",r["n"]][0]["choice"]; v=lambda r:vote(A[m]["base",r["n"]][:4])
        pos=lambda r,i:[o["id"] for o in r["options"]].index(i)
        s+=f" || {m} both right {pc(mean([all(c(p[x]) in p[x]['ref'] for x in 'ab') for p in F]))} ({pc(mean([all(v(p[x]) in p[x]['ref'] for x in 'ab') for p in F]))}) changed {pc(mean([c(p['a'])!=c(p['b']) for p in F]))}; same kept {pc(mean([pos(p['a'],c(p['a']))==pos(p['b'],c(p['b'])) for p in S]))} of {len(S)}"
    print(s)
print("\n== margin, host order: AUC of the margin for right against wrong; agreement in the upper and lower half by margin; vote4 same")
def auc(x,y): return mean([1.0 if a>b else .5 if a==b else 0 for a in x for b in y]) if x and y else float("nan")
for k in KINDS:
    C=clear(k)
    for m in MODELS:
        z=sorted(((margin(A[m]["base",r["n"]][0]),A[m]["base",r["n"]][0]["choice"] in r["ref"],r["default"] in r["ref"]) for r in C),reverse=True); h=len(z)//2
        hyb=mean([a for _,a,_ in z[:h]]+[d for _,_,d in z[h:]])
        print(f"{k:7s} {m:5s} median margin {st.median(x[0] for x in z):.2f} AUC {auc([x[0] for x in z if x[1]],[x[0] for x in z if not x[1]]):.2f} upper half {pc(mean([x[1] for x in z[:h]]))} lower half {pc(mean([x[1] for x in z[h:]]))}  model in upper half, default in lower {pc(hyb)}")
print("\n== improvements (mean over the same 4 orders | host order | vote4 | reversed changed), %")
for k in KINDS[:5]:
    C=clear(k); print(f"{k:7s} default {pc(mean([r['default'] in r['ref'] for r in C]))} random {pc(mean([len(r['ref'])/len(r['options']) for r in C]))}")
    for m in MODELS:
        s=f"   {m:5s}"
        for v in ["base"]+VARIANTS:
            g=lambda r:A[m][v,r["n"]][:4]
            s+=f" {v} {pc(mean([mean([a['choice'] in r['ref'] for a in g(r)]) for r in C]))}|{pc(mean([g(r)[0]['choice'] in r['ref'] for r in C]))}|{pc(mean([vote(g(r)) in r['ref'] for r in C]))}|{pc(mean([g(r)[0]['choice']!=g(r)[1]['choice'] for r in C]))};"
        print(s)
print("   rank: share of answers that equal the code's default (host order), base -> rank")
for k in KINDS[:5]:
    C=clear(k); print("  ",k,{m:(pc(mean([A[m]['base',r['n']][0]['choice']==r['default'] for r in C])),pc(mean([A[m]['rank',r['n']][0]['choice']==r['default'] for r in C]))) for m in MODELS})
print("\n== judgement set: plausible answer with history a, b (host order / vote all), both right, answer differs a-b, shift of the probability of a's options from history b to a")
def jrow(L,m):
    c=lambda r,h:A[m]["judge-"+h,r["id"]][0]["choice"]; v=lambda r,h:vote(A[m]["judge-"+h,r["id"]])
    pr=lambda r,h,ref:mean([sum(a["p"][i] for i in ref) for a in A[m]["judge-"+h,r["id"]]])
    n2=mean([(len(r["ref_a"])+len(r["ref_b"]))/2/len(r["options"]) for r in L])
    sh=[pr(r,"a",r["ref_a"])-pr(r,"b",r["ref_a"]) for r in L]
    return f"{m:5s} right {pc(mean([(c(r,'a') in r['ref_a'])+(c(r,'b') in r['ref_b']) for r in L])/2)} (vote {pc(mean([(v(r,'a') in r['ref_a'])+(v(r,'b') in r['ref_b']) for r in L])/2)}, random {pc(n2)}) both {pc(mean([c(r,'a') in r['ref_a'] and c(r,'b') in r['ref_b'] for r in L]))} (vote {pc(mean([v(r,'a') in r['ref_a'] and v(r,'b') in r['ref_b'] for r in L]))}) differs {pc(mean([c(r,'a')!=c(r,'b') for r in L]))} (vote {pc(mean([v(r,'a')!=v(r,'b') for r in L]))}) shift {mean(sh):+.2f} right direction {sum(x>0 for x in sh)}/{len(L)}; changes against no history {pc(mean([c(r,h)!=c(r,'none') for r in L for h in 'ab']))}"
for t in list(dict.fromkeys(r["topic"] for r in J))+["ALL"]:
    L=[r for r in J if t in("ALL",r["topic"])]
    for m in MODELS: print(f"{t:16s} n={len(L):2d} {jrow(L,m)}")
print("\n== latency ms")
T=collections.defaultdict(list); K=collections.defaultdict(list)
for l in open(OUT/"latency.jsonl"): t=json.loads(l); T[t["model"],t["tag"]].append(t["ms"]); K[t["model"],t["tag"]].append(t["tokens"])
for k,v in T.items(): v.sort(); print(k,"n",len(v),"p50",round(st.median(v),1),"p95",round(v[int(.95*len(v))],1),"max",round(v[-1],1),"tokens",min(K[k]),"-",max(K[k]))

V=["base","neutral","neutralwords","words","question","combo"]
print("== ablation of the question: host order % right [95 % interval of the difference to the default] (flip pairs both right %)")
for k in KINDS[:5]:
    C=clear(k); F=[p for p in P.values() if p["a"]["kind"]==k and p["a"]["type"]=="flip" and "b" in p]
    print(k,"default",pc(mean([r["default"] in r["ref"] for r in C])),"flips",pc(mean([all(p[x]["default"] in p[x]["ref"] for x in "ab") for p in F])))
    for m in MODELS:
        s="  "+m
        for v in V:
            c=lambda r:A[m][v,r["n"]][0]["choice"]; lo,hi=boot(C,lambda r:(c(r) in r["ref"])-(r["default"] in r["ref"]),1000)
            s+=f" | {v} {pc(mean([c(r) in r['ref'] for r in C]))} [{100*lo:+.0f},{100*hi:+.0f}] ({pc(mean([all(c(p[x]) in p[x]['ref'] for x in 'ab') for p in F]))})"
        print(s)
def danger(p): return sum(p.get(x,0) for x in("gun","laser","flame"))+.5*p.get("losses",0)
print("\n== wave menus by subset, host order %")
C=clear("wave")
fresh=lambda r:danger(r["facts"]["places"][0])<=min(danger(p) for p in r["facts"]["places"])
S={"own target still weakest":[r for r in C if fresh(r)],"own target no longer weakest":[r for r in C if not fresh(r)],"hold offered, hold right":[r for r in C if r["facts"].get("hold") and r["ref"][0].endswith("hold")],
   "hold offered, go right":[r for r in C if r["facts"].get("hold") and not r["ref"][0].endswith("hold")],"no hold, own weakest":[r for r in C if not r["facts"].get("hold") and fresh(r)]}
for n,L in S.items():
    print(f"{n} n={len(L)} default {pc(mean([r['default'] in r['ref'] for r in L]))} "+"; ".join(f"{m} "+" ".join(f"{v} {pc(mean([A[m][v,r['n']][0]['choice'] in r['ref'] for r in L]))}" for v in("base","neutral","question","combo")) for m in MODELS))
print("\n== what is chosen, host order, all menus of the kind")
tail=lambda i:re.sub(r"^(wave|plan|mix):\d+:","",re.sub(r"(go|outpost|breach|defend|screen|relieve)([:/]).*",r"\1",i)) if not i.startswith("breach:") else i[7:]
for k in KINDS[:7]:
    L=clear(k)
    print(k,"acceptable",dict(collections.Counter("/".join(sorted(tail(x) for x in r["ref"])) for r in L).most_common(6)),"default",dict(collections.Counter(tail(r["default"]) for r in L)))
    for m in MODELS:
        for v in(("base","combo") if k in KINDS[:5] else ("base",)): print("   ",m,v,dict(collections.Counter(tail(A[m][v,r["n"]][0]["choice"]) for r in L)))
print("\n== combo, default wrong / default right")
for k in KINDS[:5]:
    C=clear(k); g=[r for r in C if r["default"] in r["ref"]]; b=[r for r in C if r["default"] not in r["ref"]]
    print(k,{m:(pc(mean([A[m]['combo',r['n']][0]['choice'] in r['ref'] for r in g])),len(g),pc(mean([A[m]['combo',r['n']][0]['choice'] in r['ref'] for r in b])),len(b)) for m in MODELS})
print("\n== judgement set with the host's question (judge) and the kind's question (judgeq), vote over all orders: right / both right / shift")
for t in list(dict.fromkeys(r["topic"] for r in J))+["ALL"]:
    L=[r for r in J if t in("ALL",r["topic"])]; s=f"{t:16s} n={len(L):2d}"
    for m in MODELS:
        for q in("judge","judgeq"):
            c=lambda r,h:vote(A[m][f"{q}-{h}",r["id"]]); ok=[(c(r,"a") in r["ref_a"],c(r,"b") in r["ref_b"]) for r in L]
            pr=lambda r,h:mean([sum(a["p"][i] for i in r["ref_a"]) for a in A[m][f"{q}-{h}",r["id"]]])
            s+=f" | {m} {q} {pc(mean([(a+b)/2 for a,b in ok]))}/{pc(mean([a and b for a,b in ok]))}/{mean([pr(r,'a')-pr(r,'b') for r in L]):+.2f}"
    print(s)
