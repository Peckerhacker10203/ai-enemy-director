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
    assert(own and own.base==1 and own.funded,u.name..' '..u.unit_number..' is in no Director wave of its base')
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
-- raider walks home leaves the clutch together; the walks of a scout and of
-- another base's fighters do not hold it up.
start()
local runners=crowd()
local all={save.tanks[1],save.tanks[2],save.raider,save.held,table.unpack(runners)}
save.load()
save.resting.position=save.at(100,50)
require('campaign.brood').release(save.resting,game.tick)
assert(save.stock[save.marchers[1].unit_number].homing,'the fighters of base 2 are home')
assert(not adopt().funded,'a wave took a part of the first clutch')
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
breeds_after(together(all))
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
assert(not adopt().funded,'a wave took fighters that are not home')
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
assert(not adopt().funded,'a wave took the first clutch without its raider')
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
together(hatchlings)
print('PASS the eggs of a base without fighters are its first clutch')

-- A tier that is not unlocked yet waits (T16-R1) while the others go, also
-- when its nest falls, and marches with the first wave adopted once it is
-- unlocked, whether or not the base hatches a clutch by then.
start()
local siege={stocked('fed-tank-biter-4',13,4,save.east),stocked('fed-tank-biter-4',13,5,save.east)}
local other=save.keep(save.standing(save.unit('fed-tank-biter-4',-300,3)),save.far,2)
save.load()
play(15)
local old=together{save.tanks[1],save.tanks[2],save.raider,save.held}
equal(wave_of(siege[1]),nil,'the wave of a fighter whose tier is locked')
assert(not adopt().funded,'a wave without fighters is funded')
save.fielded['tank-4']=true
f.bury(save.east)
assert(not adopt().funded,'a wave took a fighter whose nest just fell')
play(2)
siege[2].commandable.distraction_command={type=defines.command.attack}
local row=storage.fed_cycle.bases[1]
row.clutch=nil
local wave=adopt()
equal(wave_of(siege[1]),wave,'the wave of a fighter whose tier is unlocked')
assert(wave.funded and wave.mix=='nests' and not wave.mix_front,'the wave is no Director wave with its own mix')
equal(wave_of(siege[2]),nil,'the wave of a fighter in a fight')
equal(wave_of(other),nil,'the wave of a fighter of another base')
siege[2].commandable.distraction_command=nil
row.clutch={preset='breaker',front='open',bought=game.tick,buyer=old.id,due=game.tick+600,nests={}}
wave=adopt()
equal(wave_of(siege[2]),wave,'the wave of a fighter beside a hatching clutch')
assert(row.clutch and wave.mix=='nests','the wave took a clutch that still hatches')
-- A wave's survivor that stands at its nest again is stock as any other.
wave.group.destroy()
save.standing(siege[2])
row.clutch.due=game.tick
wave=adopt()
equal(row.clutch,nil,'the hatched clutch')
assert(not wave.funded and wave.mix=='nests' and not wave.mix_front,'a wave took a survivor, or the mix of a clutch that died')
print('PASS a fighter whose tier is unlocked later joins the next wave of its base')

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
assert(save.stock[walker.unit_number].inherited,'a fighter that no wave took lost its mark')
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
