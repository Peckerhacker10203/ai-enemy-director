-- Runs only in the private matrix. Read the packed product and the engine's
-- final runtime prototypes after a freshly created map has been saved/reloaded.
local product = "factorio-enemy-director"
local rules
local supply=require("__factorio-enemy-director__/campaign/brood_supply")
local kits = {"RampantArsenalFork","combat-mechanics-overhaul","bobwarfare","bobvehicleequipment","alien-module"}
local function enabled(mod) return script.active_mods[mod] ~= nil end
local function option(key)
  local setting=settings.startup[key]
  return setting and setting.value
end
local function ore(proto)
  local found
  for _,drop in pairs(proto.loot or {}) do
    if (drop.name or drop.item)=="artifact-ore" then
      assert(not found, "duplicate artifact-ore on "..proto.name)
      found={low=assert(drop.amount or drop.amount_min or drop.count_min),
        high=assert(drop.amount or drop.amount_max or drop.count_max),
        probability=assert(drop.independent_probability or drop.probability)}
    end
  end
  return found
end
local function same_drop(a,b)
  return a and b and a.low==b.low and a.high==b.high and a.probability==b.probability
end
local function verify()
  local status=remote.call(product,"status")
  assert(type(status.credits)=="number" and status.status~="initializing","Director not initialized")
  local comp=assert(status.compatibility,"Director compatibility status missing")
  local profiles=assert(comp.integrations,"active mod map missing")
  local result={tick=game.tick,version=script.active_mods[product],signature=assert(comp.signature),active={},weapons={},loot={},settings={}}
  for name,setting in pairs(settings.startup) do
    if name:match("^rampant%-arsenal%-") or name:match("^bobmods%-vehicleequipment%-") or
       name:match("^alien%-module%-") or name=="spitter-spit-blockable" or name=="worm-spit-blockable" or name=="unit-range" then
      result.settings[name]=setting.value
    end
  end
  for _,mod in ipairs(kits) do
    local version=script.active_mods[mod]
    assert((profiles[mod] or nil)==version,"active profile mismatch "..mod)
    local audited=comp.profiles.integrations[mod]
    if version then
      assert(audited and audited.version==version and audited.verified_version,"unverified matrix pin "..mod)
    else assert(not audited,"profile for inactive mod "..mod) end
    result.active[mod]=version
  end
  local function weapon(name,exists,class,range,min_range)
    local p=prototypes.entity[name]
    assert((p~=nil)==exists,"wrong prototype presence "..name)
    if not p then return end
    local w=assert(rules.profile(p),name)
    assert(w.class==class,name.." class "..tostring(w.class))
    assert(math.abs(w.range-range)<0.01,name.." range "..tostring(w.range))
    if min_range then assert(math.abs(w.min_range-min_range)<0.01,name.." min range") end
    result.weapons[name]={class=w.class,range=w.range,min=w.min_range}
  end
  weapon("railgun-turret",enabled("space-age"),"railgun",40,3.5)
  weapon("bob-sniper-turret-1",enabled("bobwarfare"),"sniper",30)
  weapon("bob-plasma-turret-1",enabled("bobwarfare"),"plasma",50,30)
  assert((prototypes.entity["rifle-ammo-turret-rampant-arsenal"]~=nil)==(enabled("RampantArsenalFork") and option("rampant-arsenal-enableRifleTurret")),"Arsenal rifle switch")
  if enabled("RampantArsenalFork") then
    local function component(proto,id,switch)
      assert((proto[id]~=nil)==option("rampant-arsenal-"..switch),"effective "..switch.." for "..id)
    end
    component(prototypes.entity,"lite-artillery-turret-rampant-arsenal","enableAmmoTypes")
    component(prototypes.entity,"nuclear-tank-vehicle-rampant-arsenal","enableVehicle")
    component(prototypes.entity,"reinforced-pipe-rampant-arsenal","enableReinforcedPipes")
    component(prototypes.equipment,"nuclear-generator-rampant-arsenal","enableEquipment")
    local generator=prototypes.equipment["nuclear-generator-rampant-arsenal"]
    if generator then assert((generator.burner_prototype~=nil)==option("rampant-arsenal-enableNuclearGeneratorEquipmentConsuming")) end
  end
  assert((prototypes.equipment["bob-vehicle-big-turret-equipment-1"]~=nil)==enabled("bobvehicleequipment"),"vehicle equipment presence")
  if enabled("bobvehicleequipment") and not enabled("RampantArsenalFork") then
    local grid=prototypes.entity.car.grid_prototype
    assert((grid~=nil and grid.name=="bob-car")==option("bobmods-vehicleequipment-enablevehiclegrids"),"car grid switch")
  end
  if enabled("alien-module") then
    assert((prototypes.item["alien-hyper-magazine-1"]~=nil)==option("alien-module-hyper-ammo-enabled"),"hyper ammo option")
  end
  local combat=false
  for i=1,4 do combat=combat or enabled(kits[i]) end
  local extended=prototypes.entity["fed-siege-ii-spitter"]
  assert((extended~=nil)==combat,"range II prototype availability")
  if extended then
    local delta=extended.attack_parameters.range-prototypes.entity["fed-siege-spitter"].attack_parameters.range
    assert(math.abs(delta-2)<0.01,"range II final difference "..delta)
    result.range_delta=delta
  end
  local parents={["fed-reserve-spitter"]="medium-spitter",["fed-armored-biter"]="big-biter",
    ["fed-runner-biter"]="big-biter",["fed-siege-spitter"]="big-spitter"}
  if extended then parents[extended.name]="big-spitter" end
  for name,parent in pairs(parents) do
    local drop=ore(prototypes.entity[name])
    if enabled("alien-module") then
      assert(same_drop(drop,ore(prototypes.entity[parent])),"incorrect final loot: "..name)
      result.loot[name]=drop
    else assert(not drop,"alien ore without alien-module") end
  end
  if enabled("combat-mechanics-overhaul") then
    result.spit_block=option("spitter-spit-blockable")
    result.worm_block=option("worm-spit-blockable")
    result.siege=prototypes.entity["fed-siege-spitter"].attack_parameters.range
    assert(math.abs(result.siege-20*option("unit-range")/100)<.01,"final CMO siege range")
  end
  for _,side in ipairs({"enemy","player"}) do assert(game.forces[side]) end
  return result
end
-- Lua's control loader is closed after startup. Resolve optional require here
-- and skip it on the historical candidate so the RED reason is observable.
if script.active_mods[product]~="0.6.0" then rules=require("__factorio-enemy-director__/compat/weapons") end
-- Physically fire a supplied stock counter at each present ranged specialist.
-- Keep the hit distance and separately record whether the proven recipe chain
-- and prescribed two-tile margin allowed this counter under the loaded mods.
local function prepare_counters()
  local surface=game.surfaces.nauvis
  surface.request_to_generate_chunks({0,64},4)
  surface.force_generate_chunk_requests()
  storage.probes={}
  local test_force=game.create_force("counter-research-qa")
  test_force.research_all_technologies()
  local graph=prototypes.mod_data["fed-nauvis-counter-supply"].data
  local _,known=supply.maximum(graph,test_force,surface)
  for i,species in ipairs{"fed-reserve-spitter","fed-siege-spitter","fed-siege-ii-spitter"} do
    local target=prototypes.entity[species]
    if target then
      local x=(i-2)*64
      for _,entity in ipairs(surface.find_entities_filtered{area={{x-7,57},{x+33,71}}}) do
        if entity.type~="character" then entity.destroy() end
      end
      local tiles={}
      for a=x-7,x+33 do for b=57,71 do tiles[#tiles+1]={name="grass-1",position={a,b}} end end
      surface.set_tiles(tiles)
      local function place(name,dx,dy,force,direction)
        return assert(surface.create_entity{name=name,position={x+dx,64+dy},force=force,direction=direction})
      end
      place("substation",-3,0,"player")
      local source=place("electric-energy-interface",-5,3,"player")
      source.power_production=1000000
      local enemy_range=target.attack_parameters.range
      local weapon,proved="laser-turret",false
      for _,name in ipairs{"laser-turret","flamethrower-turret"} do
        for id,c in pairs(graph.counters) do
          if c.target==species and id:sub(1,#species+#name+2)==species..":"..name..":" and
              known["counter:"..id] and c.range>=enemy_range+2 and c.min<=enemy_range then
            weapon,proved=name,true;break
          end
        end
        if proved then break end
      end
      local gun=place(weapon,0,0,"player",defines.direction.east)
      if weapon=="flamethrower-turret" then assert(gun.insert_fluid{name="crude-oil",amount=100}>0) end
      local distance=math.min(gun.prototype.attack_parameters.range-1,enemy_range+1)
      local alien=place(species,distance,0,"enemy")
      alien.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none,ticks_to_wait=600}
      storage.probes[alien.unit_number]={species=species,weapon=weapon,damage=0,distance=distance,
        covers_standoff=proved}
    end
  end
end
script.on_event(defines.events.on_entity_damaged,function(event)
  local probe=storage.probes and storage.probes[event.entity.unit_number]
  if probe and event.force==game.forces.player then probe.damage=probe.damage+event.final_damage_amount end
end)
script.on_nth_tick(60,function(e)
  if storage.done then return end
  if not storage.probes then prepare_counters();return end
  if e.tick<300 then return end
  local result=verify()
  result.counter_hits={}
  for _,probe in pairs(storage.probes) do
    assert(probe.damage>0,"no physical "..probe.weapon.." hit on "..probe.species)
    result.counter_hits[probe.species]=probe
  end
  storage.done=true
  log("ED-MOD-MATRIX "..helpers.table_to_json(result))
end)
