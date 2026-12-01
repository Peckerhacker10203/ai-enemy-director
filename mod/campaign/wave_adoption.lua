-- Adoption (spec 5.2.1): a vanilla attack group that finished gathering on
-- Nauvis becomes a commanded wave. Expansion parties stay vanilla, and
-- reconnaissance units never join a wave: a recon unit found in a vanilla
-- group goes back to its party in the same tick. The wave belongs to the
-- base whose anchor is nearest its gathering position within 64 tiles.
-- The group's native command destination is never read: where the engine
-- meant to go is not witnessed. The wave layer depends on adoption, never the
-- reverse: it hands in the two wave services adoption needs (register,
-- is_wave).
local groups=require('field.recruitment')
local registry=require('field.nest_registry')
local engagements=require('field.engagements')
local map_rules=require('campaign.map_rules')
local units=require('campaign.brood_units')
local brood=require('campaign.brood')
local ordered=require('field.ordered')
local adoption={spawner_radius=32,base_radius=64,free_ticks=60}

local SPAWNER_RADIUS,BASE_RADIUS=adoption.spawner_radius,adoption.base_radius

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- Every scout tier, by unit name: fed-scout-biter-1 to -5 and the 0.20 scout.
function adoption.is_scout(name)
  return units.is_scout(name) or name:match('^fed%-scout%-biter%-%d$')~=nil
end

local function only_scouts(group)
  local members=group.members
  for _,unit in ipairs(members) do
    if not adoption.is_scout(unit.name) then return false end
  end
  return #members>0
end

-- True when the group may be adopted; otherwise false and the reason.
function adoption.eligible(group,options)
  if not group.valid then return false,'invalid' end
  if not group.is_unit_group then return false,'not_group' end
  if group.force.name~='enemy' then return false,'force' end
  if group.surface.name~='nauvis' then return false,'surface' end
  if group.is_script_driven then return false,'script' end
  local command=group.command
  if command and command.type==defines.command.build_base then return false,'expansion' end
  if not (options and options.enabled and options.recruitment=='free-units') then return false,'disabled' end
  if options.reference then return false,'reference' end
  if group.surface.peaceful_mode then return false,'peaceful' end
  if game.simulation then return false,'simulation' end
  if only_scouts(group) then return false,'recon' end
  return true
end

-- A unit with no party to go back to leaves the group as a free unit: a scout
-- is released to its nest, any other unit stands for 60 ticks and is then
-- idle for vanilla.
local function free(unit,tick)
  if adoption.is_scout(unit.name) then return brood.release(unit,tick) end
  unit.commandable.set_command{type=defines.command.stop,ticks_to_wait=adoption.free_ticks,
    distraction=defines.distraction.by_enemy}
end

-- A unit that belongs to reconnaissance or another Director party is kept out
-- of waves: one with a script-driven party group stays with it; one pledged
-- to a party is given a group command back to that party's group, or, when
-- that group is gone, leaves the party and goes as a free unit; a scout
-- pledged to no party leaves as a free unit. True when the unit was kept
-- out. is_wave(group) names the commanded waves, whose script flag is never
-- read.
function adoption.guard(unit,tick,is_wave)
  local parent=unit.commandable.parent_group
  if parent and parent.valid and not is_wave(parent) and parent.is_script_driven then return true end
  local party=groups.pledged(unit.unit_number)
  if party then
    local home=party.group
    if not (home and home.valid) then
      groups.unpledge(party,unit.unit_number)
      free(unit,tick)
    elseif home~=parent then
      unit.commandable.set_command{type=defines.command.group,group=home,use_group_distraction=true}
    end
    return true
  end
  if adoption.is_scout(unit.name) then
    free(unit,tick)
    return true
  end
  return false
end

-- The group's own spawner, or else the nearest enemy spawner within 32 tiles
-- of its gathering position (ties to the lower unit number).
local function spawner_of(group)
  local own=group.spawner
  if own and own.valid then return own end
  local p=group.position
  local best,nearest
  for _,nest in ipairs(group.surface.find_entities_filtered{position=p,radius=SPAWNER_RADIUS,type='unit-spawner',force=group.force}) do
    local d=distance(nest.position,p)
    if not best or d<nearest or (d==nearest and nest.unit_number<best.unit_number) then best,nearest=nest,d end
  end
  return best
end

-- The base whose anchor lies nearest the position within 64 tiles (ties to
-- the lower base id), or nil.
local function nearest_base(s,surface,p)
  local best,nearest
  for _,id in ipairs(ordered.keys(s.bases)) do
    local base=s.bases[id]
    local d=distance(base.anchor,p)
    if base.surface==surface and d<=BASE_RADIUS^2 and (not best or d<nearest) then best,nearest=base,d end
  end
  return best
end

-- Adopts the gathered group as a wave through register(group, base_id, tick)
-- and returns the wave, or returns nil. Recon units leave the group first, by
-- unit number; the group's spawner joins the nest registry.
function adoption.adopt(group,tick,rules,register,is_wave)
  if not adoption.eligible(group,map_rules.get()) then return end
  local members=group.members
  table.sort(members,function(a,b) return a.unit_number<b.unit_number end)
  for _,unit in ipairs(members) do adoption.guard(unit,tick,is_wave) end
  if #group.members==0 then return end
  local s=engagements.state()
  local nest=spawner_of(group)
  if nest then registry.remember(s,nest,tick) end
  local base=nearest_base(s,group.surface.index,group.position)
  return register(group,base and base.id,tick)
end

return adoption
