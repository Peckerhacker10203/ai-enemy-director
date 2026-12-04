local combat=require("field.engagements")
local budget=require("campaign.wave_budget")
local options=require("campaign.map_rules")
local native_tick=script.get_event_handler(defines.events.on_tick)

script.on_event(defines.events.on_tick,function(event)
  if native_tick then native_tick(event) end
  if not script.test_arg then return end
  local tick=event.tick
  local q=storage.recruit_check
  if not q then
    local surface=game.surfaces.nauvis
    surface.request_to_generate_chunks({320,320},2)
    surface.force_generate_chunk_requests()
    for _,entity in ipairs(surface.find_entities_filtered{area={{301,301},{354,338}}}) do
      if entity.type~="character" then entity.destroy() end
    end
    local tiles={}
    for x=301,354 do for y=301,338 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
    surface.set_tiles(tiles)
    surface.peaceful_mode=false
    local nest=assert(surface.create_entity{name="biter-spawner",position={314,320},force="enemy",raise_built=true})
    local attacker=assert(surface.create_entity{name="radar",position={326,320},force="player",raise_built=true})
    for i=1,8 do
      assert(surface.create_entity{name="small-biter",position={314+i,325},force="enemy"})
    end
    local rules=budget.rules(options.get())
    rules.recruit_limit,rules.model_missions=4,true
    storage.fed_director.credits=16
    local state=combat.state()
    -- Only the defense of a nest still recruits its free units for a fight.
    local id,n=combat.defend(state,rules,tick,nest,attacker,true)
    assert(id and n==4 and budget.book(storage.fed_director,id,n,tick,rules))
    q={id=id,started=tick}
    storage.recruit_check=q
    -- Exercise a real engine command replacement without loading another enemy AI.
    state.operations[id].group.set_command{type=defines.command.go_to_location,
      destination={310,332},distraction=defines.distraction.none}
  end
  if tick-q.started>120 and tick%60==0 then
    local status=remote.call("factorio-enemy-director","status")
    local born,bound,sampled,eligible,changed=0,0,0,0,0
    for _,row in ipairs(status.recruitment_flow or {}) do
      born,bound=born+row.births,bound+row.bound_at_birth
      sampled,eligible=sampled+row.sampled,eligible+row.eligible_at_birth
      changed=changed+row.changed_orders
    end
    if eligible>0 and changed==1 then
      assert(born>=bound and bound>0 and sampled>=eligible)
      assert(not combat.state().operations[q.id])
      log("ENEMY-DIRECTOR-PASS recruitment-flow")
      script.finish_test(true)
    end
  end
  assert(tick-q.started<3000,"missing native births, eligibility or assignment change")
end)
