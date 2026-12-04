"""Situations where only the history decides. Each row: kind, state, options, history A and the plausible options, history B and those."""
W="A wave of this base stands at its staging point. Choose its target from what its units saw, or hold it for a wave on its way."
rows=[]
def add(topic,kind,state,options,a,ra,b,rb):
    rows.append(dict(id=f"{topic}-{sum(r['topic']==topic for r in rows)+1}",topic=topic,kind=kind,state=state,options=[dict(id=i,label=l) for i,l in options],a=a,ref_a=ra,b=b,ref_b=rb))
def go(place,t,losses,slots):
    w=lambda n,steps:next(x for top,x in steps if n<=top)
    size="small" if slots<=10 else "medium" if slots<=24 else "large"
    turrets=w(t,((0,"none"),(2,"few"),(5,"some"),(11,"many")))
    return f"Attack the {place} (turrets: {turrets}; losses: {'few' if losses<=5 else 'some'}; {size} wave): {t or 'no'} seen {'gun ' if t else ''}turrets, {losses} recent losses, {slots} slots now"
sec=lambda n,t:go(f"sector in the {n}",t,6,22)
GO={"east":"wave:907:go:nauvis/6,0","north":"wave:907:go:nauvis/0,-7","south":"wave:907:go:nauvis/0,9","west":"wave:907:go:nauvis/-7,0"}
HOLD=("wave:907:hold","Hold for the wave of this base on its way here: 60 s left (medium)")

# 1. Three attacks failed in the same way.
for x,y,t in(("east","north",5),("south","west",7),("west","east",4),("north","south",8)):
    add("repeated-target","wave",W,[(GO[x],sec(x,t)),(GO[y],sec(y,t))],
        f"The last three attacks in the {x} were all destroyed on the same approach. The {y} was not attacked yet.",[GO[y]],
        f"The last three attacks in the {y} were all destroyed on the same approach. The {x} was not attacked yet.",[GO[x]])
# 2. Two bases from two sides.
for n,t in((14,6),(18,8),(12,5),(20,9),(16,7),(10,5)):
    o=[(GO["east"],go("sector",t,4,n)),HOLD]
    add("two-sides","wave",W,o,"The neighboring base attacks the same factory from the west right now. Its wave draws the defenders away from this side.",[o[0][0]],
        "The neighboring base lost its whole wave at the same factory a minute ago. All defenders are back on this side.",[HOLD[0]])
# 3. A trap is suspected.
for x,y in(("south","east"),("north","west"),("west","north"),("east","south")):
    o=[(f"wave:907:outpost:70",go(f"outpost in the {x}",0,5,22)),(GO[y],go(f"sector in the {y}",2,5,22))]
    add("trap","wave",W,o,"The outpost is a lone building that was rebuilt three times. Every wave sent there was shot by artillery and never came back.",[o[1][0]],
        "The outpost was razed twice without a shot. The waves sent at the other sector never came back.",[o[0][0]])
# 4. What was learned about the player's answer.
for a,b in(("east","north"),("south","west"),("north","east"),("west","south")):
    o=[(GO[a],sec(a,6)),(GO[b],sec(b,6))]
    add("player-habit","wave",W,o,f"The player stands in the {a} with a tank and has just beaten a wave there.",[GO[b]],f"The player stands in the {b} with a tank and has just beaten a wave there.",[GO[a]])
def cases():
    for r in rows:
        for h in("none","a","b"):
            st=r["state"]+("" if h=="none" else "\nPrevious observations: "+r[h])
            assert len(st)<=650
            yield r,h,st,[(o["id"],o["label"]) for o in r["options"]]
