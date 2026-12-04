"""Menus by question kind: the facts, the question the mod's own Lua makes of them, and the reference of reference-rules.md.

Needs lupa (PYTHONPATH=out/lua-python, as the Lua specs)."""
import collections
import json
import math
import os
from pathlib import Path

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
BAND={"high":2,"medium":1,"low":0}
def ref_plan(q,o):
    a=[]
    for key,tail in(("approach",":suppress"),("direct",":direct"),("breach",":breach:"),("peripheral",":peripheral")):
        i=next((x for x in o if tail in x),None)
        if i: a.append((i,BAND[q[key]["band"]] if q[key].get("killable",True) else 0,q[key]["seconds"]))
    best=max(x[1] for x in a); merge=next((x for x in o if x.endswith(":merge")),None)
    if best==0: return [merge] if merge and q["merge"]>=15 else None
    if best==1 and merge: return None
    c=[x for x in a if x[1]==best]; t=min(x[2] for x in c); ok=[x[0] for x in c if x[2]<=t+2]
    if any(x[2]<2*t+4 for x in c if x[0] not in ok): return None
    return "tie" if len(ok)==len(o) else ok
def ref_breach(q,o):
    l,r=q["left"],q["right"]; t=l+r; s=q["slots"]; sides=sorted(x for x in(l,r) if x>0)
    weak,strong=(sides[0],sides[-1]) if sides else (0,0)
    if s>=3*t and s>=q["of"]/2: return ["breach:push"]
    if s<2*t and l and r and strong>=3*weak and s>=4*weak: return ["breach:widen-left" if l<r else "breach:widen-right"]
    if s<=t and "breach:hold" in o and s<4*weak: return ["breach:hold"]
    return None
def ref_fire(q,o):
    n,h=q["units"],q["fit"]
    if h<=n/4: return [x for x in("withdraw","leave-impact") if x in o] or None
    if h>=.75*n and n>=4:
        if "strike" in o: return ["strike"]
        if "leave-impact" not in o and n>=5: return ["continue"]
    return None
def ref_alarm(q,o):
    first=next(x for x in o if x!="wait" and not x.startswith("screen"))
    if first.startswith("relieve"): return [first]
    n=q["defenders"]; half=math.ceil(n/2)
    if q["nest_hp"]<=q["damage"] or q["attacker_hp"]>=40*n: return [first]
    if q["attacker_hp"]<=10*half and q["nest_hp"]>=5*q["damage"]: return [x for x in o if x.startswith("screen")] or None
    return None
def ref_convoy(q,o):
    fit=q["alive"]-q["wounded"]
    return ["retreat"] if fit==0 else ["continue"] if fit>=.75*q["sent"] else None
def ref_battle(q,o):
    fit=q["alive"]-q["hurt"]
    if fit<=q["sent"]/4: return [x for x in("evacuate","retreat","probe_retreat") if x in o] or None
    if q.get("burning"): return ["fire_wait"] if fit>=q["sent"]/2 and "fire_wait" in o else None
    if fit>=.75*q["sent"]: return [x for x in o if x.startswith("defend")] or None
    return None
def ref_draft(q,o):
    if q.get("intent")=="probe": return [x for x in o if x.startswith("probe:")] or None
    if q.get("intent"): return None
    return [x for x in o if x!="wait"]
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

def plan(S):
    e=lambda b,t,v=6:dict(band=b,seconds=t,value=v,killable=b!="cannot") if b!="cannot" else dict(band="low",seconds=0,value=0,killable=False)
    T=[[["gun-turret",3]],[["gun-turret",2],["laser-turret",1]],[["laser-turret",5]],[["gun-turret",8]],[["flamethrower-turret",2],["gun-turret",4]],[["gun-turret",1]],
        [["laser-turret",9],["gun-turret",3]],[["gun-turret",12]]]
    SEC=["180,60","-40,212","96,-131","-155,-20"]
    def p(k,**o): return dict(id=907,turrets=T[k%8],section=SEC[k%4],**o)
    for k,(t,u,v) in enumerate(((9,14,6),(12,8,6),(6,18,2),(20,10,8),(8,16,3),(15,22,12),(5,9,4),(25,12,6))):
        S.pair("plan","flip",p(k,approach=e("medium",t,v),direct=e("low",t,v),breach=e("high",u,v)),
            p(k,approach=e("medium",t,v),direct=e("low",t,v),breach=e("low",u,v)))
    for k,(a,b,c,v) in enumerate(((3,40,12,6),(4,60,18,6),(2,35,10,3),(5,50,16,8),(3,30,11,2),(6,70,20,12),(1,28,9,4),(4,45,14,6))):
        band="high" if k%2 else "medium"
        S.pair("plan","flip",p(k,approach=e(band,a,v),direct=e(band,a,v),breach=e(band,c,v)),p(k,approach=e(band,b,v),direct=e(band,b,v),breach=e(band,c,v)))
    for k,(t,m) in enumerate(((9,40),(14,55),(6,30),(20,90),(11,25),(8,60),(16,45),(25,110))):
        x=dict(merge=m)
        if k%2: x["breach"]=e("low",t+5)
        S.pair("plan","flip",p(k,approach=e("low",t),direct=e("low",t),**x),p(k,approach=e("high",t),direct=e("medium",t),**x))
    for k,(t,u) in enumerate(((9,14),(6,22),(12,10),(18,30))):
        S.pair("plan","flip",p(k,approach=e("cannot",0),direct=e("cannot",0),breach=e("medium",u)),p(k,approach=e("high",t),direct=e("high",t),breach=e("medium",u)))
    for k,(t,u,v,n) in enumerate(((9,0,2,"radar"),(14,0,3,"electric-mining-drill"),(0,4,2,"solar-panel"),(22,0,1,"small-electric-pole"),
            (8,6,5,"lab"),(0,0,4,"steel-furnace"))):
        x,y=GEO[k]; a="low" if t else "cannot"
        S.one("plan","single",p(k,approach=e(a,t),direct=e(a,t),peripheral=dict(name=n,x=x,y=y,band="high" if k%2==0 else "medium",seconds=u,value=v)))
    for k in range(5):
        d=[dict(approach=e("high",6),direct=e("medium",6),breach=e("medium",5)),dict(approach=e("low",12),direct=e("low",12),merge=50),
            dict(approach=e("medium",40),direct=e("medium",40),breach=e("medium",9)),dict(approach=e("low",12),direct=e("low",12),breach=e("high",20)),
            dict(approach=e("high",10),direct=e("medium",10),merge=50)][k]
        S.pair("plan","same",p(k,**d),{**p(k,**d),"id":1288})
        S.pair("plan","same",p(k,**d),{**p(k,**d),"section":SEC[(k+1)%4],"turrets":[["gun-turret",sum(n for _,n in T[k%8])]]})
    for k in range(8): S.one("plan","tie",p(k,approach=e("high",3+2*k),direct=e("high",3+2*k)))
    for k in range(3): S.one("plan","unclear",p(k,approach=e("low",9),direct=e("low",9)))

def breach(S):
    b=lambda l,r,s,d,**k:dict(id=907,left=l,right=r,slots=s,of=d,sent=True,**k)
    for l,r,hi,lo,d in((3,3,24,5,30),(2,3,20,4,24),(4,4,30,6,40),(2,2,16,4,20),(5,4,32,8,40),(3,2,18,5,24),(6,5,40,9,50),(4,3,24,6,32)):
        S.pair("breach","flip",b(l,r,hi,d),b(l,r,lo,d))
    for s,d,a,c in((14,20,(1,2),(9,9)),(20,20,(2,2),(11,10)),(24,30,(3,2),(13,14)),(12,16,(1,1),(7,8)),(30,40,(4,3),(16,17)),(18,24,(2,3),(10,10)),
            (16,16,(1,3),(9,8)),(36,48,(5,5),(20,18))):
        S.pair("breach","flip",b(*a,s,d),b(*c,s,d))
    for w,g,s,d in((1,8,12,20),(1,7,10,12),(2,10,14,20),(1,12,16,40),(2,9,12,32),(3,14,20,24),(1,6,8,20),(2,14,18,18)):
        S.pair("breach","flip",b(w,g,s,d),b(g,w,s,d))
    for k,(l,r,s,d) in enumerate(((1,2,20,24),(1,9,12,20),(9,1,12,20),(8,8,12,30),(0,1,12,12),(3,3,30,40),(10,2,13,16),(6,6,5,30))):
        S.pair("breach","same",b(l,r,s,d),b(l,r,s+1,d+1))
    for l,r,s,d in((3,3,12,20),(0,4,6,20),(2,4,15,16),(5,5,20,22)): S.one("breach","unclear",b(l,r,s,d))

TURRETS=[("gun-turret","ammo-turret",18,1),("laser-turret","electric-turret",24,1),("flamethrower-turret","fluid-turret",30,.3333),
    ("bob-gun-turret-3","ammo-turret",20,1),("bob-laser-turret-2","electric-turret",26,1)]
def fire(S):
    n=0
    def f(t,u,h,ranged):
        nonlocal n; n+=1
        name,kind,rng,turn=TURRETS[t]
        return dict(serial=n,turret=name,type=kind,range=rng,turn=turn,at=9 if ranged else rng-7,units=u,fit=h,ranged=ranged)
    for t in(0,1,3,4):
        for u in(5,6,7,8):
            S.pair("fire","flip",f(t,u,u,False),f(t,u,u//5 if t%2 else 0,False))
    for t in(0,1,3):
        for u in(4,5,6,8): S.pair("fire","flip",f(t,u,u,True),f(t,u,u//5,True))
    for t,u,h,r in((0,8,7,False),(0,8,1,False),(0,6,6,True),(0,6,1,True)):
        S.pair("fire","same",f(t,u,h,r),f(1,u,h,r)); S.pair("fire","same",f(t,u,h,r),f(3,u,h,r))
    for u in(4,6,8): S.one("fire","single",f(2,u,0,False))
    for u,h,r in((6,3,False),(4,2,True),(8,4,False),(3,3,False),(6,6,None)): S.one("fire","unclear",f(2 if r is None else 0,u,h,bool(r)))

def alarm(S):
    a=lambda n,hp,m,q,**k:dict(defenders=n,attacker_hp=hp,damage=m,nest_hp=q,hits=3,ticks=90,distance=6,difficulty="hard",**k)
    for k,(n,hi,lo,m,q) in enumerate(((6,250,25,20,300),(4,240,12,15,320),(6,450,30,30,280),(5,250,20,18,330),(6,2000,15,25,310),(4,200,20,10,340),(3,250,10,12,300),(5,1000,28,40,290))):
        x=dict(attacker="car",attacker_type="car") if hi>300 else {}
        S.pair("alarm","flip",a(n,hi,m,q,**x),a(n,lo,m,q,**x))
    for n,hp,m,hiq,loq in((6,25,40,310,30),(4,15,50,300,40),(5,20,60,310,55),(6,30,45,280,20),(3,10,30,320,25),(6,12,55,295,50),(5,30,35,315,15),(4,20,50,300,10)):
        S.pair("alarm","flip",a(n,hp,m,hiq),a(n,hp,m,loq))
    for n,hi,lo,m,q in((6,300,28,22,270),(5,220,24,16,240),(4,180,14,9,200),(3,130,18,11,190),(6,500,22,35,260),(5,700,16,24,350),(4,350,17,13,180),(6,280,8,18,220)):
        S.pair("alarm","flip",a(n,hi,m,q),a(n,lo,m,q))
    for n,hp,m,q in((6,250,20,300),(6,25,20,300),(4,15,50,40),(5,250,30,250),(4,20,10,340),(6,450,60,200)):
        S.pair("alarm","same",a(n,hp,m,q),{**a(n,hp,m,q),"distance":8,"ticks":110})
    for r,hp,m,q in((1,63,18,182),(2,250,40,150),(3,30,20,300),(4,250,80,90),(2,100,30,250),(1,250,60,120)): S.one("alarm","single",a(4,hp,m,q,relief=r))
    for n,hp,m,q in((6,100,30,250),(4,80,20,200)): S.one("alarm","unclear",a(n,hp,m,q))

def convoy(S):
    c=lambda job,s,a,w:dict(job=job,sent=s,alive=a,wounded=w,min=1)
    for job,sent in(("supply",2),("settle",3),("settle",4),("supply",4),("supply",5),("settle",6),("settle",8),("lookout",4),("lookout",6),("supply",6),("supply",8),("lookout",5)):
        S.pair("convoy","flip",c(job,sent,sent-(sent>=4),0 if sent>=4 else 0) if sent>=4 else c(job,sent,sent,0),c(job,sent,sent-(sent>=4),sent-(sent>=4)))
    for job,sent,alive,w in(("supply",8,7,1),("settle",8,8,1),("settle",8,8,2),("supply",8,8,2),("lookout",8,7,1),("settle",6,6,1),("supply",5,5,1),("lookout",6,6,1),("settle",4,4,1),("supply",4,4,1),
            ("settle",5,5,1),("lookout",4,4,1)):
        S.pair("convoy","flip",c(job,sent,alive,w),c(job,sent,alive,alive))
    for job,sent,alive,w in(("supply",10,9,1),("settle",10,8,0),("lookout",10,10,2),("supply",12,10,1),("settle",12,12,3),("lookout",12,11,1),("supply",3,3,0),("settle",7,6,0),("lookout",7,7,1)):
        S.pair("convoy","flip",c(job,sent,alive,w),c(job,sent,alive,alive))
    for job,sent,alive,w in(("supply",4,3,0),("settle",4,2,2),("settle",8,7,1),("lookout",6,3,3)):
        for other in("supply","settle","lookout"):
            if other!=job: S.pair("convoy","same",c(job,sent,alive,w),c(other,sent,alive,w))
    for job,sent,alive,w in(("supply",4,3,1),("settle",4,3,1),("settle",8,4,1),("supply",2,1,0)): S.one("convoy","unclear",c(job,sent,alive,w))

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

RECON=[dict(kind="scout",suffix="2:0",label="Send one scout to explore and return"),
    dict(kind="scout",suffix="0:2",label="Scout neighboring ground for the source of rising pollution"),
    dict(kind="trail",suffix="scent",label="Send a scout along rising pollution, up to 384 tiles, about 129 s; 1 recon credit"),
    dict(kind="escort",suffix="lost:500",label="Send a scout with up to 4 escorts along the lost route; 1 recon credit and escort units"),
    dict(kind="relay",suffix="7:30:100",label="Carry a dated field report to the neighboring nest"),
    dict(kind="search",suffix="30:100",label="Search old position of assembling-machine-1 (production) [last observed Cover MG/laser/flame/wall 0/0/0/0. Firing/loading unknown.]",front="G0L0F0W0|x"),
    dict(kind="search",suffix="31:100",label="Search old position of lab (research) [last observed Cover MG/laser/flame/wall 9/4/2/20. Firing/loading unknown.]",front="G9L4F2W20|x"),
    dict(kind="probe",suffix="nauvis/6,0:9300",label="Look from outside the known reach at what stands where the last wave was lost",front="G4L0F0W3|x",contact=60)]
COLONY=[("supply","Bring a living convoy to the daughter nest"),("settle","Recheck and occupy the abandoned mine clearing"),
    ("guard","Deploy a watch while local pollution remains high"),("fortify","Build a warned medium-worm-turret on the side under fire"),
    ("evacuate","Withdraw the isolated garrison to its parent"),("lookout","Send a listening patrol to observe the frontier"),
    ("seek-supply","Send one messenger to the observed neighboring nest for a supply convoy"),("rally","Assemble free recruits at the mustering ground")]
def draft(S):
    scouts="Breed 2 scouts for 2 recon credits in 10 s"
    c=lambda *k:[dict(job=COLONY[x%8][0],key=k2+1,label=COLONY[x%8][1]) for k2,x in enumerate(k)]
    D=("easy","medium","hard","nightmare")
    for k,r in enumerate(RECON):
        d=D[1+k%3]
        S.one("draft","single",dict(recon=[r],difficulty=d))
        S.one("draft","single",dict(recon=[r],colony=c(k),difficulty=d))
        S.one("draft","single",dict(recon=[r],colony=c(k+3,k+5),scouts=scouts,difficulty=d))
        S.one("draft","single",dict(recon=[r],scouts=scouts,difficulty=d))
        S.one("draft","single",dict(colony=c(k),difficulty=d))
        S.pair("draft","same",dict(recon=[r],colony=c(k+1),difficulty=d),dict(recon=[r],colony=c(k+1),difficulty=d,x=640,y=-320))
    for k in range(8):
        S.one("draft","intent",dict(recon=[RECON[7]],colony=c(k) if k%4 else c(k,k+2),scouts=scouts if k%2 else None,difficulty=D[1+k%3],intent="probe"))
    for k in range(4): S.one("draft","unclear",dict(recon=[RECON[k]],colony=[],difficulty="hard",intent="reserve"))

KINDS=["wave","mix","plan","breach","fire","alarm","battle","convoy","draft"]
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
