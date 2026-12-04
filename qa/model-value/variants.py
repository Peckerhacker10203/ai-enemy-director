"""The cheap improvements of reference-rules.md: each gives state, options and question of a menu."""
import math,re
TACTIC="Which move should this group take now? Use the latest observed danger, reachable targets, and its current mission."
OPERATION="Which funded colony operation should happen next? Compare observed approaches, likely damage, recruit costs, and reserves. Scout or hold when evidence is weak."
COMPOSITION="Which mix should this base's next wave take? Use what its units saw at this front: turret types, walls, water and recent losses."
def host_question(role,ids):
    # host/DecisionQuestion.cs; its Industry question needs raid options, which the mod no longer offers.
    return TACTIC if role=="tactic" else COMPOSITION if any(i.startswith("mix:") for i in ids) else OPERATION
QUESTION=dict(
 wave="Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.",
 mix="Which mix beats the seen defense? Lasers call for laser-resistant units, flamethrowers for fire-resistant units, a line of gun turrets for tanks and artillery, water for spitters and artillery, an undefended front for a flood.",
 plan="Which plan should this wave follow? Prefer a high chance to win, then little time under fire. Wait only when every attack has a low chance to win.",
 breach="How should this wave use the hole in the defense? Push with many units against few turrets, widen toward the side with few turrets, hold outside when too few units are left.",
 fire="How should this group react to the turret fire? Withdraw when most units are badly hurt, strike a turret in range when most are healthy, otherwise continue.")
# neutral and neutralwords ask the first sentence of the kind's question, without its rule of thumb.
VARIANTS=["short","words","rank","history","question","ids","combo","neutral","neutralwords"]
TK=("gun","laser","flame"); TN=dict(gun="gun turret",laser="laser turret",flame="flamethrower turret")
def pl(n,w): return f"{n} {w}{'' if n==1 else 's'}"
def scale(n,steps):
    for lim,w in steps:
        if n<=lim: return w
def wt(n): return scale(n,((0,"none"),(2,"few"),(5,"some"),(11,"many"),(1e9,"very many")))
def wl(n): return scale(n,((0,"none"),(5,"few"),(15,"some"),(30,"many"),(1e9,"very many")))
def wu(n): return scale(n,((5,"short"),(15,"medium"),(1e9,"long")))
def wh(n): return scale(n,((20,"short"),(60,"medium"),(1e9,"long")))
def ws(n): return scale(n,((10,"small wave"),(24,"medium wave"),(1e9,"large wave")))
def wd(s,d): r=s/d; return "nearly whole" if r>=.75 else "over half" if r>=.5 else "less than half" if r>=.25 else "few left"
def turrets(p):
    t=[pl(p[k],TN[k]) for k in TK if p.get(k)]
    return " and ".join(t) if t else "no turrets"
def T(p): return sum(p.get(k,0) for k in TK)

def short(r):
    q,k=r["facts"],r["kind"]; o=[]
    from menus import go_ids
    ids=[x["id"] for x in r["options"]]
    if k=="wave":
        m=dict((i,p) for i,p in zip(go_ids(q,ids),q["places"]) if i)
        for x in r["options"]:
            p=m.get(x["id"])
            o.append((x["id"],f"{turrets(p)}, {p.get('losses',0)} losses: attack with {q['slots']} units" if p else f"{q['seconds']} s left: wait for a second wave"))
        return "Choose this wave's target, or wait.",o
    if k=="mix":
        p=q["places"][0]; seen=turrets(p)+(" and walls" if p.get("walls") else "")
        E,L=T(p),p.get("losses",0)
        why={"shore":"water","siege-line":seen,"flood":turrets(p)+", no losses","laser-shield":f"{p.get('laser',0)} of {E} turrets are lasers, {p.get('laser_kills',0)} of {L} losses by lasers",
            "fire-shield":f"{p.get('flame',0)} of {E} turrets are flamethrowers, {p.get('fire_kills',0)} of {L} losses by fire","nests":"no special reason"}
        for x in r["options"]:
            i=x["id"].split(":")[2]; o.append((x["id"],why[i]+": "+x["label"].split(":")[0]))
        return "Choose the next wave's mix.",o
    if k=="plan":
        for x in r["options"]:
            m=re.match(r"(.*) · (cannot kill|(\d+) s under fire) · value (\d+) · win (\w+)",x["label"])
            if m: o.append((x["id"],f"win {m[5]}, {m[2]}, value {m[4]}: {m[1].lower()}"))
            else: o.append((x["id"],f"{q['merge']} s left: wait and merge"))
        return "Choose this wave's plan.",o
    if k=="breach":
        for x in r["options"]:
            m=x["id"].split(":")[1]
            o.append((x["id"],{"widen-left":f"{pl(q['left'],'turret')}: widen left","widen-right":f"{pl(q['right'],'turret')}: widen right",
                "push":f"{q['slots']} of {q['of']} units left: push through","hold":f"{q['slots']} of {q['of']} units left: hold outside"}[m]))
        return "A breach is open. Choose the wave's move.",o
    if k=="fire":
        o=[(x["id"],{"continue":"Continue","withdraw":"Retreat out of turret range","strike":"Attack the turret in range","leave-impact":"Step aside"}[x["id"]]) for x in r["options"]]
        return f"{q['fit']} of {q['units']} units are healthy. {q['turret']} fires at them.",o

def words(r):
    q,k=r["facts"],r["kind"]; st=r["state"]; o=[(x["id"],x["label"]) for x in r["options"]]
    if k=="wave":
        from menus import go_ids
        m=dict((i,p) for i,p in zip(go_ids(q,[i for i,_ in o]),q["places"]) if i); out=[]
        for i,l in o:
            p=m.get(i)
            if p: l=l.rstrip()+f" (turrets: {wt(T(p))}; losses: {wl(p.get('losses',0))}; {ws(q['slots'])})"
            else: l+=f" ({wh(q['seconds'])})"
            out.append((i,l))
        return st,out
    if k=="mix":
        p=q["places"][0]; E,L=T(p),p.get("losses",0); out=[]
        def share(n,d): return "" if not d else "nearly all" if n>=.9*d else "most" if n>=.6*d else "half" if n>=.5*d else "a few" if n else "none"
        for i,l in o:
            j=i.split(":")[2]
            if j=="siege-line": l+=f" (turrets: {wt(E)}; guns: {share(p.get('gun',0),E) or 'none'})"
            if j=="flood": l+=f" (turrets: {wt(E)})"
            if j=="laser-shield": l+=f" (lasers: {share(p.get('laser',0),E) or share(p.get('laser_kills',0),L)} of them)"
            if j=="fire-shield": l+=f" (flamethrowers: {share(p.get('flame',0),E) or share(p.get('fire_kills',0),L)} of them)"
            out.append((i,l))
        return st,out
    if k=="plan":
        out=[]
        for i,l in o:
            m=re.search(r"(\d+) s under fire",l)
            if m: l=l.replace(m[0],m[0]+f" ({wu(int(m[1]))})")
            elif i.endswith(":merge"): l+=f" ({wh(q['merge'])})"
            out.append((i,l))
        return st,out
    if k=="breach":
        n=lambda x:{"breach:widen-left":wt(q["left"]),"breach:widen-right":wt(q["right"])}.get(x) or wd(q["slots"],q["of"])
        return st,[(i,f"{l} ({n(i)})") for i,l in o]
    if k=="fire":
        s=q["fit"]/q["units"]; w="most are healthy" if s>=.75 else "half are healthy" if s>=.5 else "most are badly hurt"
        return st.replace("at half health or higher.",f"at half health or higher ({w})."),o

def rank(r):
    o=[(x["id"],x["label"]) for x in r["options"]]
    first=[l for i,l in o if i==r["default"]]+[l for i,l in o if i!=r["default"]]
    cut=lambda l:l.split(" · ")[0].replace(", then the objective","")
    return (r["state"]+" The colony's own order, best first: "+"; ".join(f"{n+1}. {cut(l)}" for n,l in enumerate(first))+".")[:650],o

def history(r):
    q,k=r["facts"],r["kind"]; o=[(x["id"],x["label"]) for x in r["options"]]; t=[]
    if k=="wave":
        for p in q["places"]:
            n=T(p); d=n+.5*p.get("losses",0)
            what=("the outpost" if p.get("outpost") else "the sector")+f" with {n or 'no'} seen turret{'' if n==1 else 's'} and {p.get('losses',0)} losses"
            t.append(f"The last attack on {what} "+("was destroyed." if 2*d>=q["slots"] else "razed its target and came home."))
    if k=="mix":
        p=q["places"][0]; E,L=T(p),p.get("losses",0); g,l,f=(p.get(x,0) for x in TK)
        if l>g+f or p.get("laser_kills",0)>L/2: t.append("The last wave took the nests' mix and was destroyed by lasers.")
        elif f>g+l or p.get("fire_kills",0)>L/2: t.append("The last wave took the nests' mix and burned in flamethrower fire.")
        elif p.get("water"): t.append("The last wave took the nests' mix; its biters could not cross the water.")
        elif E>=3: t.append("The last wave took the nests' mix and was shot by guns before it reached the line.")
        else: t.append("The last wave took the nests' mix and met almost no fire.")
    if k=="plan":
        a=q["approach"]; b=a["band"]
        t.append("The last wave on the same approach "+{"high":"won and kept most of its units.","medium":"won and lost half its units.","low":"was destroyed."}[b])
        if q.get("breach"): t.append(f"The last wave through section {q['section']} "+{"high":"won and kept most of its units.","medium":"won and lost half its units.","low":"was destroyed."}[q["breach"]["band"]])
    if k=="breach":
        n=q["left"]+q["right"]
        t.append(f"The last wave of {q['slots']} slots that pushed past {n} turrets "+("broke through." if q["slots"]>=3*n else "was destroyed." if q["slots"]<2*n else "lost half its units."))
    if k=="fire":
        s=q["fit"]/q["units"]
        t.append("The last group in this state that went on "+("reached its goal." if s>=.75 else "was wiped out." if s<.5 else "lost half its units."))
    return (r["state"]+" "+" ".join(t))[:650],o

def apply(r,v):
    """(state, [(id, label)], question, {sent id: option id})"""
    ids=[x["id"] for x in r["options"]]; o=[(x["id"],x["label"]) for x in r["options"]]; st=r["state"]; ins=host_question(r["role"],ids); back={i:i for i in ids}
    if v in("short","words","rank","history"): st,o=globals()[v](r)
    if v=="question": ins=QUESTION[r["kind"]]
    if v in("combo","neutralwords"): st,o=words(r)
    if v=="combo": ins=QUESTION[r["kind"]]
    if v in("neutral","neutralwords"): ins=QUESTION[r["kind"]].split("? ")[0]+"?"
    if v=="ids":
        order=sorted(ids); new={i:f"option-{chr(97+n)}" for n,i in enumerate(order)}
        o=[(new[i],l) for i,l in o]; back={new[i]:i for i in ids}
    assert len(st)<=650 and all(len(l)<=240 for _,l in o),(v,r["kind"],len(st),max(len(l) for _,l in o))
    return st,o,ins,back
