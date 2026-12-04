-- An attack on a nest (spec 5.9.3): code answers it in the next decision, without a
-- model. Every unit the nest can spare meets the attacker; once it hit twice and the
-- nest has none to spare, the nearest nest that sees it too sends its surplus.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')

intel.propose=function() return {} end
colonies.propose=function() return {} end
local guards={}
colonies.garrison=function(n) return guards[n] or 0 end
bridge.request=function(role) assert(role=='tactic','the '..role..' model was asked about an attack on a nest') return true end

-- Nests at the given x, each with its free units; the attacker stands at 8.
local function scene(nests,difficulty)
  local f=fixture()
  f.enemy.get_evolution_factor=function() return 0 end
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  local options={brain='off',difficulty=difficulty or 'hard',experience=false,
    economy={start_credits=40,credit_cap=40,recruit_max=30}}
  local rules=budget.rules(options)
  storage.fed_director=budget.new(0,rules)
  storage.fed_director.maturity=100
  guards={}
  local w={f=f,nests={},units={}}
  for i,row in ipairs(nests) do
    local n=f.entity('unit-spawner','biter-spawner',row[1],0,f.enemy)
    n.health=350
    combat.on_spawned{spawner=n}
    w.nests[i],w.units[i]=n,{}
    for k=1,row[2] do w.units[i][k]=f.guard(n,'small-biter') end
  end
  w.attacker=f.entity('character','character',8,0,f.player)
  function w.hit(tick,nest)
    game.tick=tick
    return combat.on_damage{entity=nest or w.nests[1],cause=w.attacker,final_damage_amount=5,tick=tick}
  end
  -- The decision at the tick: the units sent, by the nest that sent them.
  function w.decide(tick,live)
    game.tick=tick
    local offer=budget.offer(storage.fed_director,rules,tick,live or 0,combat.has_alarm(tick))
    local id,count,class=planner.launch(offer,tick,options)
    if not id then return end
    assert(class=='front','a defense is booked as '..tostring(class))
    local op=combat.state().operations[id]
    assert(op and op.kind=='defend' and op.objective==w.attacker,'what left is no defense against the attacker')
    for i,n in ipairs(w.nests) do if op.nest==n then return count,i end end
  end
  return w
end
local function sent(count,nest,units,from,label)
  assert(count==units and nest==from,label..': '..tostring(count)..' units of nest '..tostring(nest))
end

-- The first hit is answered by all units but the one that stays, at once.
do
  local w=scene{{0,6}}
  assert(w.decide(600)==nil,'units left without an attack')
  assert(w.hit(615))
  local count,nest=w.decide(630)
  sent(count,nest,5,1,'the defense is not every unit the nest can spare')
  assert(not combat.has_alarm(630),'an answered attack still counts as one')
  assert(w.decide(690)==nil,'one attack was answered twice')
  local order=storage.fed_campaign_orders[1]
  assert(order.selected=='defend:'..w.nests[1].unit_number..':'..w.attacker.unit_number and order.source=='local',
    'the defense is not recorded as decided by code')
  assert(combat.state().raid_reviews[1].emergency_defense==1,'the defense is not counted')
end
print('PASS the nest sends every unit it can spare at once')

-- The bank, the unit limit and the front gate bound the defense.
do
  local w=scene{{0,12}}
  storage.fed_director.credits=3
  w.hit(615)
  sent((w.decide(630)),1,3,1,'a defense cost more than the bank holds')
  w=scene{{0,12}}
  storage.fed_director.recon_credits=2
  w.hit(615)
  assert(w.decide(630,9)==nil,'a defense left although the fronts are full')
  sent((w.decide(690)),1,11,1,'an attack that met a full front was forgotten')
end
print('PASS the limits of the fronts bound a defense')

-- Below Hard the units of the nest fight on their own (the reserve of the difficulty).
do
  local w=scene({{0,12}},'medium')
  w.hit(615)
  assert(w.decide(630)==nil and w.f.count()==0,'units were called on Medium')
end
print('PASS a defense is sent on Hard and above')

-- Relief: after the second hit, from the nearest nest that sees the attacker, above
-- its garrison of three and the guards of its colonies.
do
  local w=scene{{0,1},{30,14},{-20,14},{25,14}}
  w.hit(615)
  assert(w.decide(630)==nil,'a single hit called a neighbor')
  w.hit(645)
  local count,nest=w.decide(690)
  sent(count,nest,6,3,'the relief is not six units of the nearest nest')
  w=scene{{0,1},{20,9}}
  guards[w.nests[2]]=2
  w.hit(615) w.hit(630)
  count,nest=w.decide(690)
  sent(count,nest,4,2,'the relief took the garrison')
  w=scene{{0,1},{20,3}}
  w.hit(615) w.hit(630)
  assert(w.decide(690)==nil,'the relief left three units or fewer at home')
  assert(combat.has_alarm(690),'an attack nobody could answer was forgotten')
  -- Its units stand between the two and do see it.
  w=scene{{0,1},{46,9}}
  for _,u in ipairs(w.units[2]) do u.position={x=30,y=0} end
  w.hit(615) w.hit(630)
  assert(w.decide(690)==nil,'a neighbor met an attacker it does not see')
  w=scene{{0,1},{-10,9},{20,9}}
  w.attacker.position={x=30,y=0}
  w.hit(615) w.hit(630)
  count,nest=w.decide(690)
  sent(count,nest,6,3,'a nearer neighbor that does not see the attacker kept the relief at home')
  w=scene{{0,1},{20,9}}
  w.nests[2].active=false
  w.hit(615) w.hit(630)
  assert(w.decide(690)==nil,'an inactive nest sent relief')
end
print('PASS the nearest nest that sees the attacker sends its surplus once it hit twice')

-- An attacker gone out of sight, and an alarm older than 360 ticks, are answered by nobody.
do
  local w=scene{{0,6}}
  w.hit(615)
  w.attacker.position={x=60,y=0}
  assert(w.decide(630)==nil,'units left after an attacker out of sight of the nest')
  w=scene{{0,6}}
  w.hit(615)
  assert(w.decide(990)==nil,'units left for an alarm that had passed')
end
print('PASS a passed alarm is answered by nobody')

-- Two nests under fire in the same window keep their hits apart, and hits more than
-- 360 ticks apart are no series.
do
  local w=scene{{0,1},{20,1},{-20,9}}
  w.hit(615) w.hit(620,w.nests[2])
  assert(w.decide(630)==nil,'the hits on two nests were added up')
  w.hit(650)
  local count,nest=w.decide(690)
  sent(count,nest,6,3,'the second hit on the first nest called no neighbor')
  w=scene{{0,1},{-20,9}}
  w.hit(615) w.hit(1000)
  assert(w.decide(1050)==nil,'a hit long past counted with the new one')
end
print('PASS the hits of an attack are counted per nest and window')
