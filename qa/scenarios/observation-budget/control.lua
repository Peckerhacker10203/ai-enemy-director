-- A base of 96 registered nests, of which one is active and has a factory in view. Every
-- turn over the nests has just passed it. Within one round of them it still reports the
-- factory, which gives it a place in a draft, and sends its scout.
local combat=require("field.engagements")
local NESTS,SECOND=96,60

local function setup(tick)
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({320,64},6)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{force="enemy"}) do e.destroy() end
  for _,e in ipairs(s.find_entities_filtered{area={{196,-38},{281,38}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=196,281 do
    for y=-38,38 do tiles[#tiles+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(tiles)
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  storage.fed_combat=nil
  local q={start=tick}
  for i=1,NESTS do
    local position=i==41 and {240,0} or {330+(i%12)*8,48+math.floor(i/12)*8}
    local nest=assert(s.create_entity{name="biter-spawner",position=position,force="enemy",raise_built=true})
    if i==41 then q.nest=nest else nest.disabled_by_script=true end
  end
  for i=1,14 do
    assert(s.create_entity{name="small-biter",position={238+i%4,3+math.floor(i/4)},force="enemy"})
  end
  q.factory=assert(s.create_entity{name="assembling-machine-1",position={271,0},force="player"})
  local c=combat.state()
  assert(#c.nests==NESTS,"the registry holds "..#c.nests.." nests")
  -- The next turns of the planner and of the look for industry go to the nest after it.
  local after=c.index[q.nest.unit_number]%NESTS+1
  c.offer,c.industry_scan,c.new_origin=after,after,nil
  local d=storage.fed_director
  d.grace_until,d.next_wave,d.credits=0,0,0
  return q
end

-- The mod itself has the handler of every 15 ticks.
script.on_nth_tick(1,function(event)
  local tick=event.tick
  if not game.get_player(1) or tick<600 or tick%15~=1 then return end
  if not storage.qa_observation then
    storage.qa_observation=setup(tick)
    return
  end
  local q,s=storage.qa_observation,combat.state()
  -- One scout can be paid for, and no clutch of scouts.
  if not q.sent then storage.fed_director.recon_credits=1 end
  for _,op in pairs(s.missions or {}) do
    assert(op.nest==q.nest,"an inactive nest sent a scout")
    q.sent=q.sent or tick-q.start
  end
  for _,row in ipairs(s.raid_reviews or {}) do
    if row.recent_industry_sighting then q.reported=q.reported or tick-q.start end
  end
  if q.sent and q.reported then
    log("OBSERVATION-BUDGET "..helpers.table_to_json{sent=q.sent,reported=q.reported})
    log("ENEMY-DIRECTOR-PASS observation-budget")
    script.finish_test(true)
    return
  end
  assert(tick-q.start<=(NESTS+4)*SECOND,"96 registered nests starved the one with a factory in view: "..serpent.line{sent=q.sent,reported=q.reported})
end)
