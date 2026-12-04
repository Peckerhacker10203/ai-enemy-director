"""Print the figures of a run of ask.py: the default and d1 against the reference, orders, pairs, margins, judgement, time."""
import collections
import json
from pathlib import Path
import random
import re
import statistics as st
import sys

import judgement
from menus import KINDS

sys.stdout.reconfigure(encoding="utf8")
OUT=Path(sys.argv[1] if len(sys.argv)>1 else "out/model-value")
R=json.load(open(OUT/"menus.json",encoding="utf8")); J=judgement.rows
A=collections.defaultdict(list)
for l in open(OUT/"answers-d1.jsonl",encoding="utf8"):
    a=json.loads(l); A[a["set"],a["menu"]].append(a)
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
g=lambda r:A["base",r["n"]]
first=lambda r:g(r)[0]["choice"]
def clear(k):
    seen=set(); o=[]
    for r in R:
        key=json.dumps([r["state"],r["options"]])
        if r["kind"]==k and r["ref"] and key not in seen: seen.add(key); o.append(r)
    return o
print("== agreement with the reference, %: random, default, d1 in host order, mean of all orders, vote of all orders")
for k in KINDS:
    C=clear(k); rand=mean([len(r["ref"])/len(r["options"]) for r in C]); dft=mean([r["default"] in r["ref"] for r in C])
    host=mean([first(r) in r["ref"] for r in C]); lo,hi=boot(C,lambda r:(first(r) in r["ref"])-(r["default"] in r["ref"]))
    good=[r for r in C if r["default"] in r["ref"]]; bad=[r for r in C if r["default"] not in r["ref"]]
    print(f"{k:7s} n={len(C):3d} random {pc(rand)} default {pc(dft)} d1 {pc(host)} | {pc(mean([mean([a['choice'] in r['ref'] for a in g(r)]) for r in C]))} | {pc(mean([vote(g(r)) in r['ref'] for r in C]))}"
        f"   minus default {100*(host-dft):+4.0f} [{100*lo:+.0f},{100*hi:+.0f}]   right where default right {pc(mean([first(r) in r['ref'] for r in good]))} (n={len(good)}), where default wrong {pc(mean([first(r) in r['ref'] for r in bad]))} (n={len(bad)})")
print("\n== order: answer changed by the reverse, by any order, %; picks on the first and last place (chance = 100/n)")
for k in KINDS:
    C=[r for r in R if r["kind"]==k]; T=[r for r in C if r["tie"]]
    print(f"{k:7s} n={len(C):3d} reversed {pc(mean([first(r)!=g(r)[1]['choice'] for r in C]))}  any {pc(mean([len({a['choice'] for a in g(r)})>1 for r in C]))}"
        f"  first {pc(mean([mean([a['order'][0]==a['choice'] for a in g(r)]) for r in C]))} last {pc(mean([mean([a['order'][-1]==a['choice'] for a in g(r)]) for r in C]))} chance {pc(mean([1/len(r['options']) for r in C]))}  ties reversed {pc(mean([first(r)!=g(r)[1]['choice'] for r in T]))} (n={len(T)})")
print("\n== pairs, host order, %: flip pairs with both sides right (default, d1); same pairs whose answer stays")
P=collections.defaultdict(dict)
for r in R: P[r["pair"]][r["side"]]=r
pos=lambda r:[o["id"] for o in r["options"]].index(first(r))
for k in KINDS:
    F=[p for p in P.values() if len(p)==2 and p["a"]["kind"]==k and p["a"]["type"]=="flip"]; S=[p for p in P.values() if len(p)==2 and p["a"]["kind"]==k and p["a"]["type"]=="same"]
    print(f"{k:7s} flips {len(F):2d} default {pc(mean([all(r['default'] in (r['ref'] or ()) for r in p.values()) for p in F]))} d1 {pc(mean([all(first(r) in (r['ref'] or ()) for r in p.values()) for p in F]))}; same {len(S):2d} kept {pc(mean([pos(p['a'])==pos(p['b']) for p in S]))}")
print("\n== margin, host order: agreement in the upper and the lower half by margin, %")
for k in KINDS:
    z=sorted(((margin(g(r)[0]),first(r) in r["ref"]) for r in clear(k)),reverse=True); h=len(z)//2
    print(f"{k:7s} median margin {st.median(x[0] for x in z):.2f} upper {pc(mean([x[1] for x in z[:h]]))} lower {pc(mean([x[1] for x in z[h:]]))}")
print("\n== what is chosen, host order")
tail=lambda i:re.sub(r"^(wave|mix):\d+:","",re.sub(r"(go|outpost|defend|worm_guard)([:/]).*",r"\1",i))
for k in KINDS:
    L=clear(k); count=lambda f:dict(collections.Counter(f(r) for r in L).most_common())
    print(k,"acceptable",count(lambda r:"/".join(sorted(tail(x) for x in r["ref"]))),"default",count(lambda r:tail(r["default"])),"d1",count(lambda r:tail(first(r))))
print("\n== judgement set, vote over all orders, %: right, right for both histories; shift of the probability of a's options from history b to a")
for t in list(dict.fromkeys(r["topic"] for r in J))+["ALL"]:
    L=[r for r in J if t in("ALL",r["topic"])]; c=lambda r,h:vote(A["judge-"+h,r["id"]]); ok=[(c(r,"a") in r["ref_a"],c(r,"b") in r["ref_b"]) for r in L]
    pr=lambda r,h:mean([sum(a["p"][i] for i in r["ref_a"]) for a in A["judge-"+h,r["id"]]])
    print(f"{t:16s} n={len(L):2d} right {pc(mean([(a+b)/2 for a,b in ok]))} both {pc(mean([a and b for a,b in ok]))} shift {mean([pr(r,'a')-pr(r,'b') for r in L]):+.2f}")
T=sorted(a["ms"] for L in A.values() for a in L); K=[a["tokens"] for L in A.values() for a in L]
print("\n== time, ms: p50",round(st.median(T),1),"p95",round(T[int(.95*len(T))],1),"max",T[-1],"answers",len(T),"tokens",min(K),"-",max(K))
