"""Situations where only the history decides. Each row: kind, state, options, history A and the plausible options, history B and those."""
from variants import host_question
W="A wave of this base stands at its staging point. Choose its target from what its units saw, or hold it for a wave on its way."
M="The next wave of this base gets a clutch. Choose its mix from what the base's units saw at this front."
P="A wave of this base is about to attack. Choose its plan from what its units saw."
B="A wave of this base saw a breach in the defense. Choose its move."
F="Choose one feasible mission or hold reserves. Difficulty hard."
rows=[]
def add(topic,kind,state,options,a,ra,b,rb):
    rows.append(dict(id=f"{topic}-{sum(r['topic']==topic for r in rows)+1}",topic=topic,kind=kind,role="tactic" if kind in("plan","breach") else "operation",
        state=state,options=[dict(id=i,label=l) for i,l in options],a=a,ref_a=ra,b=b,ref_b=rb))
sec=lambda n,t:f"Attack the sector in the {n} with {t} seen gun turrets, 6 recent losses, 22 slots now"
GO={"east":"wave:907:go:nauvis/6,0","north":"wave:907:go:nauvis/0,-7","south":"wave:907:go:nauvis/0,9","west":"wave:907:go:nauvis/-7,0"}
HOLD=("wave:907:hold","Hold for the wave of this base on its way here: 60 s left")
SIEGE=("mix:3:siege-line","Siege line: 6 gun turrets and walls seen at the east approach"); NEST=("mix:3:nests","Nests' mix: the base's own spawn by evolution")
LASER=("mix:3:laser-shield","Laser shield: lasers are 5 of 10 seen turrets at the east approach"); SHORE=("mix:3:shore","Shore: water seen at the east approach")
FIRE=("mix:3:fire-shield","Fire shield: flamethrowers are 5 of 10 seen turrets at the east approach")

# 1. Three attacks failed in the same way (target).
for x,y,t in(("east","north",5),("south","west",7),("west","east",4),("north","south",8)):
    add("repeated-target","wave",W,[(GO[x],sec(x,t)),(GO[y],sec(y,t))],
        f"The last three attacks in the {x} were all destroyed on the same approach. The {y} was not attacked yet.",[GO[y]],
        f"The last three attacks in the {y} were all destroyed on the same approach. The {x} was not attacked yet.",[GO[x]])
# 2. Three attacks failed in the same way (mix).
for o,name,why in(([SIEGE,LASER,NEST],("Siege line","Laser shield"),("before they reached the line","without hurting a turret")),
        ([SIEGE,FIRE,NEST],("Siege line","Fire shield"),("in the same fire","in front of the wall")),
        ([SHORE,SIEGE,NEST],("Shore","Siege line"),("out of range of any target","at the water")),
        ([LASER,FIRE,NEST],("Laser shield","Fire shield"),("by flamethrowers","by lasers"))):
    ids=[i for i,_ in o]
    add("repeated-mix","mix",M,o,f"The last three waves took {name[0]} and all died {why[0]}.",[i for i in ids if i!=ids[0]],
        f"The last three waves took {name[0]} and each broke through and razed the factory behind.",[ids[0]])
    add("repeated-mix","mix",M,o,f"{name[0]} failed three times in a row here. {name[1]} won the only time it was tried.",[ids[1]],
        f"{name[1]} failed three times in a row here. {name[0]} won the only time it was tried.",[ids[0]])
# 3. The player repairs the same section after two minutes.
for s,t in(("180,60",9),("-40,212",14),("96,-131",7),("-155,-20",11)):
    o=[("plan:907:suppress",f"Suppress 4 gun turrets, then the objective · {t} s under fire · value 6 · win medium"),(f"plan:907:breach:{s}",f"Breach at section {s} · {t} s under fire · value 6 · win medium")]
    add("repair-habit","plan",P,o,f"The player repairs section {s} two minutes after every attack. The last attack there ended 40 s ago, so the hole is still open.",[o[1][0]],
        f"The player repairs section {s} two minutes after every attack. The last attack there ended five minutes ago, so the hole is closed again.",[o[0][0]])
    w=[("plan:907:direct",f"Strike the objective directly · {t} s under fire · value 6 · win medium"),("plan:907:merge","Wait and merge · 50 s left")]
    add("repair-habit","plan",P,w,"The turrets on the way are damaged now. The player repairs them in 20 s, as after every attack.",[w[0][0]],
        "The turrets on the way are whole. The player never repairs. A second wave joins in 15 s and doubles the strength.",[w[1][0]])
# 4. Two bases from two sides.
for n,t in((14,6),(18,8),(12,5),(20,9),(16,7),(10,5)):
    o=[(GO["east"],f"Attack the sector with {t} seen gun turrets, 4 recent losses, {n} slots now"),HOLD]
    add("two-sides","wave",W,o,"The neighboring base attacks the same factory from the west right now. Its wave draws the defenders away from this side.",[o[0][0]],
        "The neighboring base lost its whole wave at the same factory a minute ago. All defenders are back on this side.",[HOLD[0]])
# 5. A weak base saves, a strong one acts.
for job,l in(("supply","Bring a living convoy to the daughter nest"),("settle","Recheck and occupy the abandoned mine clearing"),("guard","Deploy a watch while local pollution remains high"),
        ("lookout","Send a listening patrol to observe the frontier"),("rally","Assemble free recruits at the mustering ground"),("fortify","Build a warned medium-worm-turret on the side under fire")):
    o=[(f"colony:1:{job}:1",f"F1 {l} @0,0"),("wait","Hold units at nests")]
    add("save-or-act","draft",F,o,"This base lost four waves in ten minutes. Only three units are left to guard its nests, and the player is near.",["wait"],
        "This base has forty idle units and a full bank. The player has not been seen for twenty minutes.",[o[0][0]])
# 6. A trap is suspected.
for l,r,s,d in((2,2,14,18),(3,2,16,20),(1,2,9,12),(3,3,18,24),(4,3,20,24),(2,3,15,16)):
    o=[("breach:push",f"Push through the breach with {s} of {d} slots"),("breach:hold",f"Hold outside the breach with {s} of {d} slots")]
    if l>=3: o=[("breach:widen-left",f"Widen the breach to the left, where {l} seen turrets stand")]+o
    add("trap","breach",B,o,"Two earlier waves went in through this gap and none came back. The player leaves it open on purpose.",[i for i,_ in o if i!="breach:push"],
        "An earlier wave went in through this gap, razed fourteen buildings and came home. The player has not closed it yet.",["breach:push"])
for x,y in(("south","east"),("north","west"),("west","north"),("east","south")):
    o=[(f"wave:907:outpost:70",f"Attack the outpost in the {x} with no seen turrets, 5 recent losses, 22 slots now"),(GO[y],f"Attack the sector in the {y} with 2 seen gun turrets, 5 recent losses, 22 slots now")]
    add("trap","wave",W,o,"The outpost is a lone building that was rebuilt three times. Every wave sent there was shot by artillery and never came back.",[o[1][0]],
        "The outpost was razed twice without a shot. The waves sent at the other sector never came back.",[o[0][0]])
# 7. What was learned about the player's answer.
for a,b in(("east","north"),("south","west"),("north","east"),("west","south")):
    o=[(GO[a],sec(a,6)),(GO[b],sec(b,6))]
    add("player-habit","wave",W,o,f"The player stands in the {a} with a tank and has just beaten a wave there.",[GO[b]],f"The player stands in the {b} with a tank and has just beaten a wave there.",[GO[a]])
def cases():
    for r in rows:
        for h in("none","a","b"):
            st=r["state"]+("" if h=="none" else "\nPrevious observations: "+r[h])
            assert len(st)<=650
            yield r,h,st,[(o["id"],o["label"]) for o in r["options"]],host_question(r["role"],[o["id"] for o in r["options"]])
