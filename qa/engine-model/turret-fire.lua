local active_mods=require('active-mods')
-- Private fixture. An ordinary loaded gun fires on an autonomous group.
-- Model traffic and every combat order come from the released mod and host.
local function arrange(tick)
  local s=game.surfaces.nauvis
  local p={x=288,y=64}
  s.request_to_generate_chunks(p,2)
  s.force_generate_chunk_requests()
  for _,e in pairs(s.find_entities_filtered{area={{255,28},{335,100}}}) do e.destroy() end
  local tiles={}
  for x=255,335 do for y=28,100 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles)
  s.peaceful_mode=false
  local gun=assert(s.create_entity{name="gun-turret",position=p,force="player"})
  local group=s.create_unit_group{position={302,64},force="enemy"}
  local members={}
  for i=1,2 do
    local u=assert(s.create_entity{name="behemoth-biter",position={301+i,63+i},force="enemy"})
    u.health=u.max_health*.40
    group.add_member(u)
    members[i]=u
  end
  group.set_autonomous()
  assert(gun.insert{name="firearm-magazine",count=10}==10)
  storage.trial={start=tick,gun=gun,group=group,members=members,key="fire:g"..group.unique_id}
end

local function distances(trial)
  local values={}
  for i,u in ipairs(trial.members) do
    if u.valid and trial.gun.valid then
      local a,b=u.position,trial.gun.position
      values[i]=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
    end
  end
  return values
end

script.on_event(defines.events.on_tick,function(event)
  if storage.finished then return end
  local snap=remote.call("factorio-enemy-director","status")
  if not storage.trial then
    if snap.status=="ready" then arrange(event.tick) end
    return
  end
  local t=storage.trial
  local counts=snap.turret_reaction
  if not t.choice then
    for _,row in ipairs(snap.recent_decisions or {}) do
      if row.role=="tactic" and row.group==t.key and row.chosen and counts.applied>0 then
        t.choice={id=row.chosen,tick=row.tick,issued=row.observed,options=row.options}
        t.before=distances(t)
      end
    end
  end
  if t.choice then
    local after=distances(t)
    local outside=0
    local range=t.gun.valid and t.gun.prototype.attack_parameters.range or 18
    for i,d in pairs(after) do if t.before[i] and t.before[i]<=range and d>range+1 then outside=outside+1 end end
    if t.choice.id~="withdraw" or outside>0 then
      local report={phase="complete",active_mods=active_mods(),gun_damage=t.gun.valid and t.gun.damage_dealt,choice=t.choice,
        counters=counts,before=t.before,after=after,range=range,withdrew=outside,finished=event.tick,
        autonomous=not t.group.valid or not t.group.is_script_driven}
      helpers.write_file("engine-model.json",helpers.table_to_json(report),false,0)
      storage.finished=true
      game.server_save("engine-model-proof")
      return
    end
  end
  assert(event.tick-t.start<600,"Missing actual turret fire, applied model answer or physical withdrawal")
end)
