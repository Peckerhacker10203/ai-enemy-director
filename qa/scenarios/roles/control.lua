-- The units a nest hatches, by startup setting (design 5.3.4). Forty nests of
-- the two Nauvis kinds stand in smoke at a fixed evolution, and every unit the
-- engine hatches is counted by name and taken away, so the nest hatches on.
--
--   off            fed-native-roles off (the default): vanilla units only
--   default        fed-native-roles default at 0.95: each role of the table
--                  hatches, and no artillery above tier 1
--   default-early  the same at 0.3, where tier 1 hatches: the artillery
--                  spitter hatches, and only its tier 1 is in the nests
--   nightmare      fed-native-hatching nightmare at 1.0: tier 5 hatches
--
-- A variant passes when the nests' own entries (the prototype read) and the
-- units that hatched are exactly the expected ones. It logs ROLES <variant>
-- <json>.
local NAME='roles'
local roles=require('campaign.roles')

local SPAWNERS={'biter-spawner','spitter-spawner'}
local VANILLA={'small-biter','medium-biter','big-biter','behemoth-biter',
  'small-spitter','medium-spitter','big-spitter','behemoth-spitter'}
local VARIANTS={}

local function add(list,names) for _,name in ipairs(names) do list[#list+1]=name end end

-- The names of a role at the tiers.
local function tiers(role,from,to)
  local names={}
  for tier=from,to do names[#names+1]=assert(roles.name(role,tier),role..' has no tier '..tier) end
  return names
end

-- What the vanilla curves hatch at 0.95 and at 1.0: medium, big and behemoth
-- biters from the biter spawner, and the same tiers of spitters from the
-- spitter spawner.
local function late_vanilla()
  return {'medium-biter','big-biter','behemoth-biter','medium-spitter','big-spitter','behemoth-spitter'}
end

-- The roles of the biter spawner at 0.95 and at 1.0: tiers 2 to 4 of the
-- three plain roles, tiers 3 and 4 of the two counters.
local function late_roles()
  local names={}
  for _,role in ipairs{'swarm','runner','tank'} do add(names,tiers(role,2,4)) end
  for _,role in ipairs{'mirror','ceramic'} do add(names,tiers(role,3,4)) end
  return names
end

VARIANTS.off={evolution=0.95,hatches=late_vanilla(),listed={}}

do
  local hatches=late_vanilla()
  add(hatches,late_roles())
  VARIANTS.default={evolution=0.95,hatches=hatches,listed={roles.name('artillery',1)},
    unlisted={roles.name('artillery',2),roles.name('artillery',3),roles.name('artillery',4),roles.name('artillery',5),
      roles.name('swarm',5),roles.name('spitter',5)}}
end

do
  local hatches={'small-biter','medium-biter','small-spitter'}
  for _,role in ipairs{'swarm','runner','tank'} do add(hatches,tiers(role,1,2)) end
  add(hatches,{roles.name('artillery',1)})
  VARIANTS['default-early']={evolution=0.3,hatches=hatches,listed={roles.name('artillery',1)},
    unlisted={roles.name('artillery',2),roles.name('artillery',3),roles.name('artillery',4),roles.name('artillery',5)}}
end

do
  local hatches=late_vanilla()
  add(hatches,late_roles())
  local five={}
  for _,role in ipairs{'swarm','runner','tank','mirror','ceramic','spitter'} do add(five,tiers(role,5,5)) end
  add(hatches,five)
  VARIANTS.nightmare={evolution=1.0,hatches=hatches,listed=five,unlisted={roles.name('artillery',5)}}
end

-- Units to hatch before the sets are read: the rarest expected unit has a
-- share of about one in a hundred of the hatches.
local SAMPLE=3000
local LIMIT=60000

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end

local function sorted(set)
  local names={}
  for name in pairs(set) do names[#names+1]=name end
  table.sort(names)
  return names
end

local function setup(variant)
  local row=VARIANTS[variant]
  local o={x=4000,y=4000}
  local s=game.surfaces.nauvis
  for x=o.x-64,o.x+128,32 do
    for y=o.y-64,o.y+128,32 do s.request_to_generate_chunks({x,y},0) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x-64,o.y-64},{o.x+128,o.y+128}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  s.peaceful_mode=false
  game.map_settings.enemy_evolution.enabled=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_evolution_factor(row.evolution,s)
  local nests={}
  for i=0,39 do
    local name=i%4==3 and 'spitter-spawner' or 'biter-spawner'
    local nest=assert(s.create_entity{name=name,position=at(o,(i%8)*10,math.floor(i/8)*10),force='enemy'},'no room for a nest')
    nests[#nests+1]=nest
  end
  return {variant=variant,start=game.tick,nests=nests,hatched={},count=0,logged={}}
end

-- What the two spawner prototypes list, whatever the evolution.
local function listed_entries()
  local entries={}
  for _,name in ipairs(SPAWNERS) do
    for _,entry in ipairs(prototypes.entity[name].result_units) do entries[entry.unit]=true end
  end
  return entries
end

local function finish(q,m,failures)
  q.done=true
  m.failures=failures
  log('ROLES '..q.variant..' '..helpers.table_to_json(m))
  if #failures>0 then error(NAME..' '..q.variant..': '..table.concat(failures,'; ')) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

local function judge(q)
  local row=VARIANTS[q.variant]
  local failures,m={},{evolution=row.evolution,count=q.count,ticks=game.tick-q.start,hatched=q.hatched}
  local function expect(ok,message) if not ok then failures[#failures+1]=message end end
  local expected={}
  for _,name in ipairs(row.hatches) do expected[name]=true end
  for _,name in ipairs(sorted(expected)) do
    expect(prototypes.entity[name],name..' is no prototype')
    expect((q.hatched[name] or 0)>0,name..' never hatched')
  end
  for _,name in ipairs(sorted(q.hatched)) do expect(expected[name],name..' hatched, which this setting does not expect') end
  local entries=listed_entries()
  m.listed=sorted(entries)
  for _,name in ipairs(row.listed) do expect(entries[name],name..' is in no nest') end
  for _,name in ipairs(row.unlisted or {}) do expect(not entries[name],name..' is in a nest') end
  if q.variant=='off' then
    for name in pairs(entries) do
      expect(not name:find('^fed%-'),name..' is in a nest while the roles are off')
    end
    for _,name in ipairs(sorted(entries)) do
      local vanilla=false
      for _,own in ipairs(VANILLA) do vanilla=vanilla or own==name end
      expect(vanilla,name..' is no vanilla unit')
    end
  end
  finish(q,m,failures)
end

script.on_event(defines.events.on_entity_spawned,(function()
  local id=defines.events.on_entity_spawned
  local product=assert(script.get_event_handler(id),'the product listens to no hatching')
  return function(event)
    product(event)
    local q=storage.qa_roles
    if not q or q.done then return end
    local unit=event.entity
    q.hatched[unit.name]=(q.hatched[unit.name] or 0)+1
    q.count=q.count+1
    unit.destroy()
  end
end)(),script.get_event_filter(defines.events.on_entity_spawned))

script.on_nth_tick(60,function(event)
  local variant=script.test_arg
  if not variant or event.tick<60 then return end
  assert(VARIANTS[variant],NAME..': unknown variant '..tostring(variant))
  local q=storage.qa_roles
  if not q then
    q=setup(variant)
    storage.qa_roles=q
    return
  end
  if q.done then return end
  for _,nest in ipairs(q.nests) do nest.surface.pollute(nest.position,400) end
  if q.count>=SAMPLE then return judge(q) end
  if event.tick-q.start>=LIMIT then
    q.done=true
    error(NAME..' '..variant..': '..q.count..' units hatched in '..LIMIT..' ticks '..helpers.table_to_json(q.hatched))
  end
end)
