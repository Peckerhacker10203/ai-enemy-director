"""Menus by question kind: the facts, the question the mod's own Lua makes of them, and the reference of reference-rules.md.

Needs lupa (PYTHONPATH=out/lua-python, as the Lua specs)."""
import collections
import json
import math
import os
from pathlib import Path
import re

PROJECT=Path(__file__).resolve().parents[2]
runtimes={}


def build(kind,facts):
    """The question of the kind for the facts, as session.request gets it, and the mod's default; None when nothing is asked."""
    from lupa.lua52 import LuaRuntime,lua_type
    def plain(v):
        if lua_type(v)!="table": return v
        d={k:plain(x) for k,x in v.items()}
        return [d[i] for i in range(1,len(d)+1)] if d and set(d)==set(range(1,len(d)+1)) else d
    if kind not in runtimes:
        os.chdir(PROJECT)
        lua=LuaRuntime(unpack_returned_tuples=True)
        lua.globals().kind=kind
        runtimes[kind]=(lua,lua.execute(Path(__file__).with_name("menus.lua").read_text("utf8")))
    lua,builders=runtimes[kind]
    question=builders[kind](lua.table_from(facts,recursive=True))
    return None if question is None else plain(question)


def questions():
    """The question of each kind, as the host asks it."""
    source=(PROJECT/"host/DecisionQuestion.cs").read_text("utf8")
    return {name.lower():text for name,text in re.findall(r'internal const string (\w+) = "(.*?)";',source)}


GEO=[(200,0),(0,-200),(0,300),(-200,0),(200,200),(-200,-200),(200,-200),(-200,200)]

# ---------- references ----------
def ref_wave(q,o):
    g={}
    for p,i in zip(q["places"],go_ids(q,o)):
        if i: g[i]=p.get("gun",0)+p.get("laser",0)+p.get("flame",0)+.5*p.get("losses",0)
    r=sorted(g.items(),key=lambda x:x[1]); b=r[0][1]
    if q.get("hold"):
        hold=next(x for x in o if x.endswith(":hold"))
        if b==0 or q["slots"]>=4*b: pass
        elif q["slots"]<=2*b and q["seconds"]>=20: return [hold]
        else: return None
    if len(r)>1:
        if r[1][1]==b: return "tie"
        if r[1][1]<2*b+3: return None
    return [r[0][0]]
def go_ids(q,o):
    """The option id of each place, or None when it is not offered."""
    out=[]
    for k,p in enumerate(q["places"]):
        s="nauvis/%d,%d"%(math.floor(p["x"]/32),math.floor(p["y"]/32))
        i=f"wave:{q['id']}:go:{s}"; j=f"wave:{q['id']}:outpost:{61+k}"
        out.append(i if i in o else j if j in o else None)
    return out
def ref_mix(q,o):
    p=q["places"][0]; g,l,f=(p.get(k,0) for k in("gun","laser","flame")); E=g+l+f; L=p.get("losses",0)
    dom=lambda n,k:(E>=3 and n>=.75*E) or (L>=6 and k>=.75*L)
    dl,df=dom(l,p.get("laser_kills",0)),dom(f,p.get("fire_kills",0))
    if dl and df or p.get("water") and (dl or df): return None
    pick="shore" if p.get("water") else "laser-shield" if dl else "fire-shield" if df else \
        "siege-line" if E>=3 and g>=.75*E else "flood" if E<=1 and L==0 and not p.get("walls") else None
    i="mix:3:"+str(pick)
    return [i] if i in o else None
def ref_battle(q,o):
    fit=q["alive"]-q["hurt"]
    if fit<=q["sent"]/4: return [x for x in("evacuate","retreat","probe_retreat") if x in o] or None
    if q.get("burning"): return ["fire_wait"] if fit>=q["sent"]/2 and "fire_wait" in o else None
    if fit>=.75*q["sent"]: return [x for x in o if x.startswith("defend")] or None
    return None
REF={k[4:]:v for k,v in list(globals().items()) if k.startswith("ref_")}

# ---------- facts ----------
class Set:
    def __init__(s): s.rows=[]; s.n=0
    def pair(s,kind,typ,a,b):
        s.n+=1
        for side,q in(("a",a),("b",b)): s.rows.append(dict(kind=kind,pair=f"{kind}-{s.n}",type=typ,side=side,facts=q))
    def one(s,kind,typ,a):
        s.n+=1; s.rows.append(dict(kind=kind,pair=f"{kind}-{s.n}",type=typ,side="a",facts=a))
def at(i,**k): x,y=GEO[i%len(GEO)]; return dict(x=x,y=y,**k)

def wave(S):
    i=0
    def w(places,**k):
        d=dict(id=907,slots=20,target_slots=16,seconds=60); d.update(k); d["places"]=places; return d
    for lo,hi in((2,14),(1,8),(3,20),(0,6),(4,24),(2,9),(5,30),(1,12)):
        g,h=i,i+1+i%3; i+=1
        S.pair("wave","flip",w([at(g,gun=lo),at(h,gun=hi)]),w([at(g,gun=hi),at(h,gun=lo)]))
    for t,lo,hi in((3,0,40),(3,2,30),(3,0,20),(3,5,60),(6,0,50),(6,4,60),(1,0,16),(1,1,24)):
        g,h=i,i+1+i%3; i+=1
        S.pair("wave","flip",w([at(g,gun=t,losses=lo),at(h,gun=t,losses=hi)]),w([at(g,gun=t,losses=hi),at(h,gun=t,losses=lo)]))
    for t in(3,4,5,6,7,8):
        g,h=i,i+1+i%3; i+=1
        f=lambda L:[at(g,gun=t),at(h,outpost=True,losses=L)]
        if t%2: f=lambda L:[at(g,outpost=True,losses=L),at(h,gun=t)]
        S.pair("wave","flip",w(f(0)),w(f(6*t+10)))
    for k,s in enumerate((8,10,12,14,16,18,20,22)):
        g,h=i,i+1+i%3; i+=1; lo=k%3
        more=[at(h,gun=3*s)] if k%2 else []
        f=lambda t:w([at(g,gun=t)]+more,slots=s,target_slots=(23,44)[k%4>1],seconds=(45,60,90,110)[k%4],hold=True)
        S.pair("wave","flip",f(lo),f(s))
    for k,(t,a,b) in enumerate(((6,8,30),(5,9,24),(4,8,20),(7,12,32),(3,6,16),(8,14,40))):
        g=i; i+=1
        f=lambda s:w([at(g,gun=t)],slots=s,target_slots=(23,44)[k%2],seconds=50+10*k,hold=True)
        S.pair("wave","flip",f(a),f(b))
    # Full menus: two sectors, an outpost and hold.
    for k,(s,t) in enumerate(((10,14),(12,16),(14,20),(8,12),(16,24),(12,14))):
        g,h,o=i,i+1+i%3,i+5; i+=1
        f=lambda own,L:w([at(g,gun=own),at(h,gun=3*t),at(o,outpost=True,losses=L)],slots=s,target_slots=(23,44)[k%2],seconds=40+10*k,hold=True)
        S.pair("wave","flip",f(t,4*t+10),f(1,4*t+10)); S.pair("wave","flip",f(t,4*t+10),f(t,0))
    for k,(a,b,c) in enumerate(((2,9,30),(1,8,24),(3,12,40),(2,10,26),(4,14,40),(1,7,20))):
        g,h,o=i,i+1+i%3,i+5; i+=1
        f=lambda x,y:w([at(g,gun=x),at(h,gun=y),at(o,outpost=True,losses=2*c)])
        S.pair("wave","flip",f(a,b),f(b,a))
    base=[([at(0,gun=2),at(1,gun=12)],{}),([at(2,gun=12,losses=10),at(3,gun=3)],{}),([at(4,gun=5),at(5,outpost=True)],{}),
        ([at(6,gun=1)],dict(slots=12,target_slots=23,hold=True)),([at(7,gun=14)],dict(slots=12,target_slots=23,hold=True)),
        ([at(1,gun=2,laser=1),at(3,gun=10,laser=5)],{}),([at(0,gun=4,losses=30),at(2,gun=4)],{}),([at(5,gun=9,losses=4),at(7,gun=1,losses=4)],{})]
    for k,(p,o) in enumerate(base):
        S.pair("wave","same",w(p,**o),w(p,**{**o,"id":1288}))
        turned=[dict(x,x=GEO[(GEO.index((x["x"],x["y"]))+3)%8][0],y=GEO[(GEO.index((x["x"],x["y"]))+3)%8][1]) for x in p]
        S.pair("wave","same",w(p,**o),w(turned,**o))
    for k in range(8): S.one("wave","tie",w([at(k,gun=1+k,losses=2*k),at(k+1+k%3,gun=1+k,losses=2*k)]))
    for p,o in(([at(0,gun=6),at(1,gun=8)],{}),([at(0,gun=5)],dict(slots=14,target_slots=23,hold=True)),([at(2,gun=9)],dict(slots=14,target_slots=23,hold=True,seconds=8))):
        S.one("wave","unclear",w(p,**o))

def mix(S):
    i=0
    def m(**k):
        nonlocal_g=k.pop("g"); return dict(places=[at(nonlocal_g,**k)])
    for a,b in((8,2),(6,0),(9,3),(12,2),(5,1),(20,4)):
        for x,y in(("gun","laser"),("gun","flame"),("laser","flame")):
            i+=1; wl=i%2==0
            S.pair("mix","flip",m(g=i,walls=wl,**{x:a,y:b}),m(g=i,walls=wl,**{x:b,y:a}))
    for k,n in enumerate((6,4,10,14,3,20)): i+=1; S.pair("mix","flip",m(g=i,gun=k%2),m(g=i,gun=n))
    for k,(n,wl) in enumerate(((8,1),(6,0),(12,1),(4,0),(16,1),(1,0),(0,0),(9,0))):
        i+=1; S.pair("mix","flip",m(g=i,gun=n,walls=bool(wl)),m(g=i,gun=n,walls=bool(wl),water=True))
    for n in(8,12,20,30): i+=1; S.pair("mix","flip",m(g=i,losses=n,laser_kills=round(.9*n)),m(g=i,losses=n,fire_kills=round(.9*n)))
    for k,p in enumerate((dict(gun=8,walls=True),dict(laser=8,gun=2),dict(flame=6,gun=1),dict(),dict(gun=1),dict(gun=5,water=True),
            dict(laser=5,losses=12,laser_kills=11),dict(gun=12,losses=20))):
        S.pair("mix","same",m(g=k,**p),m(g=k+3,**p))
    for k,p in enumerate((dict(laser=8,water=True),dict(gun=4,laser=4),dict(gun=3,laser=3,flame=3),dict(walls=True),dict(flame=6,water=True,walls=True),
            dict(gun=2,losses=9),dict(laser=4,flame=4,walls=True))): S.one("mix","unclear",m(g=k,**p))

def battle(S):
    n=0
    def b(**k):
        nonlocal n; n+=1; return dict(serial=n,hurt_age=20,**k)
    for sent in(4,5,6,7,8):
        for worm in(False,True):
            S.pair("battle","flip",b(sent=sent,alive=sent,hurt=0,shot=True,worm=worm),b(sent=sent,alive=sent,hurt=sent-sent//5,shot=True,worm=worm))
            d=sent-1
            if d>=.75*sent: S.pair("battle","flip",b(sent=sent,alive=d,hurt=0,shot=True,worm=worm),b(sent=sent,alive=d,hurt=d-sent//5,shot=True,worm=worm))
    for sent in(4,5,6,7,8):
        S.pair("battle","flip",b(sent=sent,alive=sent,hurt=0,shot=True),b(sent=sent,alive=sent,hurt=0,shot=True,burning=True))
        S.pair("battle","flip",b(sent=sent,alive=sent,hurt=0,burning=True,shot=True),b(sent=sent,alive=sent,hurt=sent-sent//5,burning=True,shot=True))
    for sent in(4,6,8): S.one("battle","single",b(sent=sent,alive=sent//2,hurt=sent//2-sent//5,stalled=True))
    for sent in(4,6,8):
        S.pair("battle","same",b(sent=sent,alive=sent,hurt=0,shot=True),{**b(sent=sent,alive=sent,hurt=0,shot=True),"hits":1})
    for sent in(6,8): S.one("battle","unclear",b(sent=sent,alive=sent//2,hurt=0,stalled=True,shot=True))

KINDS=["wave","mix","battle"]
def make():
    S=Set()
    for k in KINDS: globals()[k](S)
    out=[]; skipped=collections.Counter()
    for r in S.rows:
        q={k:v for k,v in r["facts"].items() if v is not None}
        m=build(r["kind"],json.loads(json.dumps(q)))
        if not m or len(m["options"])<2: skipped[r["kind"]]+=1; continue
        ids=[o["id"] for o in m["options"]]; ref=REF[r["kind"]](q,ids)
        r.update(m); r["tie"]=ref=="tie"; r["ref"]=ref if isinstance(ref,list) else None
        assert r["default"] in ids,(r["default"],ids)
        out.append(r)
    return out,skipped
