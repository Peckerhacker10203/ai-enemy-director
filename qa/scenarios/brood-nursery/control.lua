local combat=require("field.engagements")
local groups=require("field.recruitment")
local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")
local actions=require("campaign.strategy_actions")
local contacts=require("field.contact_map")
local map_rules=require("campaign.map_rules")
local function rules()
  local r=budget.rules(map_rules.get())
  r.model_missions=true
  return r
end

local function arrange(tick)
  local surface=game.surfaces.nauvis
  local x,y=352,128
  surface.request_to_generate_chunks({x,y},2);surface.force_generate_chunk_requests()
  for _,e in ipairs(surface.find_entities_filtered{area={{x-48,y-48},{x+50,y+48}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for dx=-48,50 do for dy=-48,48 do tiles[#tiles+1]={name="grass-1",position={x+dx,y+dy}} end end
  surface.set_tiles(tiles);surface.peaceful_mode=false
  game.forces.player.technologies["gun-turret"].researched=true
  game.forces.enemy.set_evolution_factor(0.40,surface)
  local nest=assert(surface.create_entity{name="biter-spawner",position={x,y},force="enemy",raise_built=true})
  local point={x=x+32,y=y}
  local target=assert(surface.create_entity{name="radar",position=point,force="player"})
  local units={}
  for i=1,12 do
    local p={x=x-11+math.floor(i/4)*2,y=y-3+(i%4)*2}
    units[#units+1]=assert(surface.create_entity{name="medium-biter",position=p,force="enemy"})
  end
  local s=combat.state()
  local r=rules()
  -- A controlled midgame offer supplies eight recruits from this one nest.
  -- The actual roster, booking, movement, objective hits and report use the director.
  r.recruit_limit=8
  local id,count=combat.launch(s,r,tick,nest,target,"objective",true)
  assert(id and count==8 and budget.book(storage.fed_director,id,count,tick,r),"could not fund eight real attackers")
  storage.qa_nursery={nest=nest,point=point,sector=contacts.sector(target.position),
    front=contacts.front_key(nest,target),target=target,group=id,units=units,started=tick,op=s.operations[id]}
end

local function buy(q,tick)
  local status=brood.status(q.sector,q.front,tick)
  log("BROOD-TRIAL "..serpent.line(q.op.trial).." hits="..q.op.hits.." phase="..q.op.phase..
    " radar_valid="..tostring(q.target.valid))
  assert(not q.target.valid and status.samples==1,"the finished radar operation produced no reliable trial")
  for _,u in ipairs(q.units) do if u.valid then u.destroy() end end
  local surface=q.nest.surface
  local target=assert(surface.create_entity{name="radar",position=q.point,force="player"})
  local list=actions.brood_candidates({{kind="objective",nest=q.nest,target=target}},tick,rules())
  local option
  for _,o in ipairs(list) do if o.id=="incubate-ranged" then option=o end end
  assert(option,"no paid response to observed lack of ranged animals")
  local before=storage.fed_director.credits
  assert(actions.purchase(option,tick,rules()),"controlled choice did not purchase the clutch")
  assert(before-storage.fed_director.credits==4 and brood.status(nil,nil,tick).queued==4)
  q.paid=tick
  target.destroy()
end

local function verify(q,tick)
  local st=brood.status(nil,nil,tick)
  if tick<q.paid+900 then assert(st.born==0,"clutch hatched early") end
  if st.born==0 then return end
  assert(st.born==4 and st.queued==0 and st.spent==4)
  local public=remote.call("factorio-enemy-director","status").brood
  assert(public.fronts==1 and public.samples==1 and public.comparisons==0 and public.ranged==nil,
    "the public report must summarize witnessed trials without inventing a global mix")
  if not q.hatched then q.hatched=tick;return end
  -- Leave four seconds for a real spawned unit to acquire an idle command.
  if tick-q.hatched<240 then return end
  local animals=q.nest.surface.find_entities_filtered{name="fed-reserve-spitter",position=q.nest.position,radius=20}
  assert(#animals==4,"new reserves left the hatchery before recruitment")
  for _,u in ipairs(animals) do
    assert(brood.origin(u)==q.nest.unit_number and groups.eligible(u,q.nest),"paid orphan could not be recruited")
  end
  local g,_,n=groups.form(q.nest,animals,4)
  assert(g and n==4)
  for _,u in ipairs(animals) do assert(u.commandable.parent_group==g) end
  log(string.format("BROOD-NURSERY confirmed radar trial=%d reserve charge=4 eggs=4 hatched after=%d recruited=%d",
    q.group,q.hatched-q.paid,n))
  log("ENEMY-DIRECTOR-PASS brood-nursery");script.finish_test(true)
end

script.on_nth_tick(11,function(e)
  if not script.test_arg or not game.get_player(1) or e.tick<600 then return end
  local q=storage.qa_nursery
  if not q then arrange(e.tick)
  elseif not q.paid and not combat.state().operations[q.group] then buy(q,e.tick)
  elseif q.paid then verify(q,e.tick) end
  assert(e.tick<7200,"nursery operation timed out")
end)
