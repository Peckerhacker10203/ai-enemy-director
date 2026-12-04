-- The fighters a 0.20.21 save (save_020) keeps at its nests join a wave of
-- their base whatever became of their nest or their tier, and hold no brood
-- room for ever (spec 5.9.7).
local f,save

local function equal(got,want,what)
  if got~=want then error(string.format('%s: got %s, want %s',what,tostring(got),tostring(want)),2) end
end
local function start()
  save=dofile('qa/lua/save_020.lua')
  f=save.f
end
-- Standing at a nest of base 1, as stocked fighters do.
local function stocked(name,x,y,nest) return save.keep(save.standing(save.unit(name,x,y)),nest,1) end
-- Eleven more runners fill the east nest.
local function crowd()
  local list={}
  for i=1,11 do list[i]=stocked('fed-runner-biter-3',12,6+i,save.east) end
  return list
end
local function ordered(t) return require('field.ordered').keys(t) end
-- The save plays on for so many seconds; a fighter of base 1 on its way home
-- arrives within one of them.
local function play(seconds)
  for _=1,seconds do
    for _,id in ipairs(ordered(storage.fed_brood.stock)) do
      local record=storage.fed_brood.stock[id]
      if record.homing and record.unit.valid and record.base==1 and not record.unit.name:find('scout',1,true) then
        record.unit.position=save.at(record.homing.tile.x,record.homing.tile.y)
      end
    end
    save.step(game.tick+60)
  end
end
local function wave_of(u)
  local parent=u.commandable.parent_group
  return parent and storage.fed_waves.records[storage.fed_waves.groups[parent.unique_id] or parent.unique_id]
end
local function together(list)
  local wave=wave_of(list[1])
  for _,u in ipairs(list) do
    local own=wave_of(u)
    assert(own and own.base==1,u.name..' '..u.unit_number..' is in no Director wave of its base')
    equal(own,wave,'the wave of '..u.name..' '..u.unit_number)
  end
  return wave
end
-- A vanilla group of the west nest gathers and is adopted.
local function adopt()
  local natives={}
  for i=1,6 do natives[i]=save.unit('medium-biter',1,-i,save.west) end
  local group=save.group_of(natives,1,-3)
  save.handlers.on_unit_group_finished_gathering{group=group,tick=game.tick}
  return assert(storage.fed_waves.records[group.unique_id],'the native group was not adopted')
end
-- The next adopted wave takes them all along.
local function go_with(list)
  local wave=adopt()
  equal(together(list),wave,'the wave of the fighters')
  return wave
end
-- The wave carries a stocked fighter.
local function brought(wave)
  for _,u in ipairs(wave.group.members) do
    if save.stock[u.unit_number] then return true end
  end
  return false
end
local function kill(u)
  local party=u.commandable.parent_group
  for i,other in ipairs(party and party.members or {}) do
    if other==u then table.remove(party.members,i) break end
  end
  f.bury(u)
end
-- The wave falls, and with it all scouts: the nursery breeds new ones.
local function breeds_after(wave)
  for _,u in ipairs{table.unpack(wave.group.members)} do kill(u) end
  for _,id in ipairs(ordered(storage.fed_brood.stock)) do
    local u=storage.fed_brood.stock[id].unit
    if u.valid and u.name:find('scout',1,true) then kill(u) end
  end
  storage.fed_director.recon_credits=2
  play(2)
  assert(storage.fed_brood.scout_jobs[save.west.unit_number],'the scout nursery breeds no scouts')
end

-- The east nest falls a second after the load. A wave that is adopted while the
-- raider walks home leaves the clutch together, and calls it once it is complete;
-- the walks of a scout and of another base's fighters do not hold it up.
start()
local runners=crowd()
local all={save.tanks[1],save.tanks[2],save.raider,save.held,table.unpack(runners)}
save.load()
save.resting.position=save.at(100,50)
require('campaign.brood').release(save.resting,game.tick)
assert(save.stock[save.marchers[1].unit_number].homing,'the fighters of base 2 are home')
assert(not brought(adopt()),'a wave took a part of the first clutch')
save.step(save.tick+60)
f.bury(save.east)
play(15)
local first=together(all)
assert(save.stock[save.resting.unit_number].homing and save.stock[save.marchers[1].unit_number].homing,'the walkers are home')
breeds_after(first)
print('PASS the fighters of a nest that falls after the load join the first clutch')

-- The east nest fell with the save: its fighters belong to what is left of
-- their base.
start()
runners=crowd()
all={save.tanks[1],save.tanks[2],save.raider,save.held,table.unpack(runners)}
f.bury(save.east)
save.load()
play(15)
breeds_after(go_with(all))
print('PASS the fighters of a nest that fell with the save join the first clutch')

-- The same when nobody else of the base waits: they alone are its clutch, and
-- no wave takes them on the way. One another mod gives to the player and one
-- that dies on the way hold up nobody.
start()
runners=crowd()
for _,u in ipairs{save.tanks[1],save.tanks[2],save.raider} do kill(u) end
storage.fed_brood.assault_jobs={}
f.bury(save.east)
save.load()
assert(not brought(adopt()),'a wave took fighters that are not home')
table.remove(runners).force=f.player
kill(table.remove(runners))
adopt()
play(5)
together(runners)
print('PASS a base whose only fighters lost their nest has a first clutch')

-- The first clutch waits for the raider on its way home, and goes with the next
-- adopted wave once the raider died there.
start()
storage.fed_brood.assault_jobs={}
save.load()
assert(not brought(adopt()),'a wave took the first clutch without its raider')
kill(save.raider)
local next_wave=adopt()
equal(together{save.tanks[1],save.tanks[2],save.held},next_wave,'the wave of the first clutch')
print('PASS the first clutch waits for a living raider only')

-- The old eggs alone are a first clutch as well.
start()
for _,u in ipairs{save.tanks[1],save.tanks[2],save.raider,save.held} do kill(u) end
save.load()
play(12)
local hatchlings={}
for _,id in ipairs(ordered(save.stock)) do
  local u=save.stock[id].unit
  if id>save.native.unit_number and u.name:find('^medium') then hatchlings[#hatchlings+1]=u end
end
equal(#hatchlings,2,'the hatched eggs')
go_with(hatchlings)
print('PASS the eggs of a base without fighters are its first clutch')

-- A tier that is not unlocked yet waits (T16-R1) while the others go, also
-- when its nest falls, and marches with the first wave adopted once it is
-- unlocked, whether or not the base hatches a clutch by then.
start()
local siege={stocked('fed-tank-biter-4',13,4,save.east),stocked('fed-tank-biter-4',13,5,save.east)}
local other=save.keep(save.standing(save.unit('fed-tank-biter-4',-300,3)),save.far,2)
save.load()
play(15)
local old=go_with{save.tanks[1],save.tanks[2],save.raider,save.held}
equal(wave_of(siege[1]),nil,'the wave of a fighter whose tier is locked')
assert(not brought(adopt()),'a wave took a fighter whose tier is locked')
save.fielded['tank-4']=true
f.bury(save.east)
assert(not brought(adopt()),'a wave took a fighter whose nest just fell')
play(2)
siege[2].commandable.distraction_command={type=defines.command.attack}
local row=storage.fed_cycle.bases[1]
row.clutch=nil
local wave=adopt()
equal(wave_of(siege[1]),wave,'the wave of a fighter whose tier is unlocked')
assert(brought(wave) and wave.mix=='nests' and not wave.mix_front,'the wave is no Director wave with its own mix')
equal(wave_of(siege[2]),nil,'the wave of a fighter in a fight')
equal(wave_of(other),nil,'the wave of a fighter of another base')
siege[2].commandable.distraction_command=nil
row.clutch={preset='breaker',front='open',bought=game.tick,buyer=old.id}
local jobs=storage.fed_brood.assault_jobs
jobs[save.west.unit_number]={nest=save.west,units={'medium-biter'},prices={2},remaining=1,due=game.tick+600,expires=game.tick+2400,assault=1}
wave=adopt()
equal(wave_of(siege[2]),wave,'the wave of a fighter beside a hatching clutch')
assert(row.clutch and wave.mix=='nests','the wave took a clutch that still hatches')
-- A wave's survivor that stands at its nest again is stock as any other.
wave.group.destroy()
save.standing(siege[2])
jobs[save.west.unit_number]=nil
wave=adopt()
equal(row.clutch,nil,'the hatched clutch')
assert(not brought(wave) and wave.mix=='nests' and not wave.mix_front,'a wave took a survivor, or the mix of a clutch that died')
print('PASS a fighter whose tier is unlocked later joins the next wave of its base')

-- Fighters of a tier that is not unlocked yet are no clutch by themselves: the next
-- dispatched wave buys one, and they go with it once they are unlocked.
start()
for _,u in ipairs{save.tanks[1],save.tanks[2],save.raider,save.held} do kill(u) end
storage.fed_brood.assault_jobs={}
local locked=stocked('fed-tank-biter-4',13,4,save.east)
save.load()
play(1)
wave=adopt()
equal(wave_of(locked),nil,'the wave of a fighter whose tier is locked')
storage.fed_director.credits=20
require('campaign.wave_cycle').on_dispatch(storage.fed_combat,wave,game.tick,
  require('campaign.wave_budget').rules(require('campaign.map_rules').get()))
row=storage.fed_cycle.bases[1]
assert(row.order or row.clutch and row.clutch.buyer==wave.id,'a fighter that cannot go keeps its base from buying a clutch')
save.fielded['tank-4']=true
repeat play(1) until row.clutch and row.clutch.ready
go_with{locked}
print('PASS a base whose only fighters are locked buys a clutch')

-- A walk home that just ended, 40 tiles short, is walked again: the fighter is
-- not home, so no wave takes it from there, and its walk goes on.
start()
local walker=stocked('fed-tank-biter-4',13,4,save.east)
save.load()
play(15)
walker.position=save.at(60,4)
require('campaign.brood').release(walker,game.tick)
local homing=assert(save.stock[walker.unit_number].homing,'the fighter does not walk home')
walker.commandable.command=nil
save.handlers.on_ai_command_completed{unit_number=walker.unit_number,result=defines.behavior_result.fail,was_distracted=false,tick=game.tick}
save.fielded['tank-4']=true
adopt()
equal(wave_of(walker),nil,'the wave of a fighter that is not home')
equal(save.stock[walker.unit_number].homing,homing,'the walk home of a fighter after a wave was adopted')
assert(save.stock[walker.unit_number].clutch,'a fighter that no wave took left its clutch')
print('PASS a fighter whose walk home just ended joins no wave from there')

-- A runner that escorts a trip whose party the engine took apart stays with
-- its trip, and one in a native group with its group.
start()
local escort=save.keep(save.unit('fed-runner-biter-3',6,60),save.east,1)
save.broken_trip.recruits[escort.unit_number]=true
local joined=save.keep(save.unit('fed-runner-biter-3',30,0),save.east,1)
local natives=save.group_of({save.unit('medium-biter',30,1,save.west),joined},30,0)
save.load()
for _,u in ipairs{escort,joined} do
  equal(u.commandable.command,nil,'the command of a fighter in a party')
  equal(save.stock[u.unit_number].homing,nil,'the walk home of a fighter in a party')
end
play(1)
equal(escort.commandable.parent_group,save.broken_trip.group,'the party of the escort')
equal(joined.commandable.parent_group,natives,'the group of the runner')
play(70)
assert(save.stock[escort.unit_number],'the escort left the stock')
print('PASS the escort of a trip stays with its trip')

-- A stocked fighter whose group ended walks home from where it wanders and goes
-- with the next wave of its base, whatever the group was: a wave, a trip or a
-- defense party. A fighter in a fight walks once it is over. A hatchling that
-- waits for its clutch and a scout are none.
for _,party in ipairs{'wave','trip','defense'} do
  start()
  local fighter=stocked('fed-runner-biter-3',12,6,save.east)
  if party=='trip' then
    fighter.position=save.at(6,60)
    save.broken_trip.recruits[fighter.unit_number]=true
  end
  save.load()
  local record=save.stock[fighter.unit_number]
  local waves,engagements=require('campaign.waves'),require('field.engagements')
  if party=='trip' then
    play(1)
    equal(fighter.commandable.parent_group,save.broken_trip.group,'the group of the fighter')
    kill(save.broken_trip.scout)
  else
    play(15)
    local wave=go_with{save.tanks[1],fighter}
    fighter.position=save.at(90,40)
    waves.dissolve(wave,'disabled')
    if party=='defense' then
      -- It is home again and its nest calls it.
      fighter.position=save.at(12,6)
      save.standing(fighter)
      local attacker=f.entity('character','character',20,10,f.player)
      local rules=require('campaign.wave_budget').rules(require('campaign.map_rules').get())
      rules.recruit_limit,rules.reserve=1,1
      local id=engagements.defend(storage.fed_combat,rules,game.tick,save.east,attacker,false,0)
      local op=assert(id and storage.fed_combat.operations[id],'the nest does not defend itself')
      assert(op.recruits[fighter.unit_number],'the fighter does not defend its nest')
      f.bury(attacker)
    end
  end
  equal(record.inherited,nil,'the mark of a fighter in a '..party)
  fighter.position=save.at(90,40)
  local enemy={type=defines.command.attack}
  fighter.commandable.distraction_command=enemy
  save.step(game.tick+120)
  equal(fighter.commandable.parent_group,nil,'the group of the fighter after its '..party)
  equal(record.homing,nil,'the walk home of a '..party..' fighter in a fight')
  fighter.commandable.distraction_command=nil
  save.step(game.tick+60)
  assert(record.homing and fighter.commandable.command.type==defines.command.go_to_location,
    'the fighter wanders on after its '..party)
  equal(wave_of(fighter),nil,'the wave of a fighter on its way home')
  play(2)
  assert(not record.homing and record.inherited,'the fighter is not home after its '..party)
  if party=='trip' then
    -- The base's first clutch still hatches.
    play(15)
    go_with{save.tanks[1],fighter}
  else
    local next_wave=adopt()
    equal(wave_of(fighter),next_wave,'the wave of a fighter that came home from its '..party)
  end
  equal(record.inherited,nil,'the mark of a fighter in a wave')
end
print('PASS a fighter whose wave, trip or defense ended walks home and joins the next wave')

-- Left as they are: a fighter that its trip still counts on though its group is
-- gone, a hatchling that waits for its clutch, a scout, one of a record without a
-- home, and one whose last nest fell, which leaves the stock. A walk home goes on
-- as it began.
start()
local pledged=stocked('fed-runner-biter-3',12,6,save.east)
local waiting=stocked('fed-runner-biter-3',12,7,save.east)
local homeless=stocked('fed-runner-biter-3',12,8,save.east)
local lone=save.keep(save.standing(save.unit('fed-runner-biter-3',-300,5)),save.far,2)
save.load()
play(15)
local function wander(u)
  u.position=save.at(90,40)
  if u.commandable.parent_group then
    local members=u.commandable.parent_group.members
    for i,other in ipairs(members) do if other==u then table.remove(members,i) break end end
  end
  u.commandable.parent_group=nil
  u.commandable.command={type=defines.command.wander,radius=10}
end
local wave=go_with{pledged,waiting,homeless}
for _,u in ipairs{pledged,homeless,lone,save.resting} do wander(u) end
wander(waiting)
save.standing(waiting)
storage.fed_combat.missions[77]={id=77,recruits={[pledged.unit_number]=true}}
save.stock[homeless.unit_number].home=nil
f.bury(save.far)
require('campaign.brood').update(game.tick,{model_missions=true,difficulty='medium',scout_minimum=0},nil)
for what,u in pairs{pledged=pledged,waiting=waiting,scout=save.resting,homeless=homeless,lone=lone} do
  local record=save.stock[u.unit_number]
  assert(not (record and (record.homing or record.inherited)),'the '..what..' fighter was sent home')
  equal(u.commandable.command.type,u==waiting and defines.command.stop or defines.command.wander,'the command of the '..what..' fighter')
end
equal(save.stock[lone.unit_number],nil,'the stock record of a fighter without a base')
storage.fed_combat.missions[77]=nil
local function sweep(tick)
  require('campaign.brood').update(tick,{model_missions=true,difficulty='medium',scout_minimum=0},nil)
  return save.stock[pledged.unit_number].homing
end
local walk=assert(sweep(game.tick+60),'the fighter of an ended trip wanders on')
equal(sweep(game.tick+120),walk,'the walk home')
print('PASS a fighter that is spoken for, waits, or has no home is not sent home')
