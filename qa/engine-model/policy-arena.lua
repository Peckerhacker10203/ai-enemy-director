-- Fixed exposure, force, terrain and roster across policies. The companion only
-- creates the initial scene and counts ordinary engine events.
local config=require('qa-config')
local mode=config.policy
local start,window=2400,1500
local origin={x=0,y=0}
local function snap()
  return mode~='vanilla' and remote.call('factorio-enemy-director','status') or {}
end
script.on_init(function()
  local s=game.surfaces.nauvis
  s.peaceful_mode=true
  game.map_settings.enemy_expansion.enabled=false
  local generation=s.map_gen_settings
  generation.autoplace_controls['enemy-base']={frequency=0,size=0,richness=0}
  s.map_gen_settings=generation
end)

local function setup(tick)
  local s=game.surfaces.nauvis
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  s.request_to_generate_chunks(origin,3)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  for _,e in ipairs(s.find_entities_filtered{area={{-64,-64},{64,64}}}) do e.destroy() end
  local tiles={}
  for y=-40,40 do for x=-40,52 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  s.set_tiles(tiles)
  storage.nest=assert(s.create_entity{name='biter-spawner',position=origin,force='enemy',raise_built=true})
  local opening=helpers.json_to_table(config.opening)
  storage.roster={}
  for i=1,24 do
    local name=i%2==0 and 'small-biter' or 'small-spitter'
    local unit=assert(s.create_entity{name=name,position=opening.roster[i],force='enemy'})
    storage.roster[unit.unit_number]=true
  end
  storage.targets,storage.health={},{}
  local function place(name,pos,role)
    local ent=assert(s.create_entity{name=name,position=pos,force='player'})
    storage.targets[ent.unit_number]=role
    storage.health[ent.unit_number]=ent.health
    return ent
  end
  local guarded=place(opening.covered_name,opening.covered,'covered')
  local exposed=place(opening.open_name,opening.open,'open')
  local gun=place('gun-turret',opening.turret,'turret')
  assert(gun.insert{name='firearm-magazine',count=opening.magazines}==opening.magazines)
  for _,pos in ipairs(opening.walls) do place('stone-wall',pos,'wall') end
  local current=snap()
  storage.result={mode=mode,start=tick,duration=window,opening=opening,
    opening_hp={covered=guarded.health,open=exposed.health},damage={},
    lost=0,destroyed={},choices={},departures=0}
  if mode~='vanilla' then
    assert(mode=='reference' or current.host and current.host.roles.operation=='ready' and
      current.host.roles.tactic=='ready','host unready at common start tick')
    storage.result.credit_start=current.credits
    storage.start_departures=current.operation_count
    storage.start_committed=current.units_committed
    storage.start_objective_hits=current.combat and current.combat.paid_objective_hits
    storage.logged={}
  end
end

script.on_event(defines.events.on_entity_spawned,function(e)
  if storage.nest and e.spawner==storage.nest then e.entity.destroy() end
end)
script.on_event(defines.events.on_entity_damaged,function(e)
  if not storage.result or storage.done then return end
  local target=storage.targets[e.entity.unit_number or -1]
  if target and e.force==game.forces.enemy then
    local r=storage.result
    local id=e.entity.unit_number
    local hp=math.min(storage.health[id],math.max(0,e.final_damage_amount))
    storage.health[id]=storage.health[id]-hp
    r.damage[target]=(r.damage[target] or 0)+hp
    r.first_hit=r.first_hit or (e.tick-r.start)
  end
end)
script.on_event(defines.events.on_entity_died,function(e)
  if not storage.result or storage.done then return end
  local id=e.entity.unit_number
  if id and storage.roster[id] then storage.result.lost=storage.result.lost+1 end
  local target=id and storage.targets[id]
  if target and e.force==game.forces.enemy then
    local counts=storage.result.destroyed
    counts[target]=(counts[target] or 0)+1
  end
end)
script.on_event(defines.events.on_tick,function(e)
  if e.tick==start then setup(e.tick) end
  local r=storage.result
  if not r or storage.done or e.tick%15~=0 then return end
  local current=snap()
  if mode~='vanilla' then
    for _,row in ipairs(current.recent_decisions or {}) do
      if row.event=='choice' and row.observed>=start then
        local id=row.role..'/'..row.group..'/'..row.observed
        if not storage.logged[id] then
          storage.logged[id]=true
          r.choices[#r.choices+1]={role=row.role,chosen=row.chosen,offered=row.options,tick=row.tick-start}
        end
      end
    end
    r.departures=current.operation_count-storage.start_departures
    r.committed=current.units_committed-storage.start_committed
    if storage.start_objective_hits then
      r.paid_objective_hits=current.combat.paid_objective_hits-storage.start_objective_hits
    end
    r.credit_end=current.credits
    r.brain=current.host and current.host.brain_status
  end
  if e.tick>=start+window then
    storage.done=true
    helpers.write_file('policy-arena.json',helpers.table_to_json(r),false,0)
  end
end)
