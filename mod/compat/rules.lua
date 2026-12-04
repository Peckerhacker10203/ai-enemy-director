-- Profile keys isolate observations and host lessons across mod/setting changes.
local bases=require('field.bases')
local trail=require('field.trail')
local weapons=require('compat.weapons')
local rules={}
-- The Director's part of the profile in combat and Mother Brain memory keys.
-- Advance it when Director changes the rules that interpret those observations.
-- 0.30 replaced the units that 0.20 trials were measured with.
rules.REVISION='0.30'

local function hash(text)
  local value=5381
  for i=1,#text do value=(value*33+text:byte(i))%4294967296 end
  return string.format('%08x',value)
end

local function flatten(value)
  if type(value)~='table' then return type(value)..':'..tostring(value) end
  local parts={}
  for k,v in pairs(value) do parts[#parts+1]=flatten(k)..'='..flatten(v) end
  table.sort(parts)
  return '{'..table.concat(parts,';')..'}'
end

function rules.describe(active,startup)
  local rows={}
  for name,version in pairs(active or {}) do
    local revision=name=='factorio-enemy-director' and rules.REVISION or version
    rows[#rows+1]='mod/'..name..'='..revision
  end
  for name,setting in pairs(startup or {}) do
    -- Older saves have no hatching key. Both neutral presets still use
    -- exactly the prototype values that produced their existing lessons.
    local neutral_hatching=name=='fed-native-hatching' and (setting.value=='map-default' or setting.value=='medium')
    if not neutral_hatching then rows[#rows+1]='setting/'..name..'='..flatten(setting.value) end
  end
  table.sort(rows)
  return {signature='p1-'..hash(table.concat(rows,'\n'))}
end

-- What a base learned of the turrets as places holds while this stays the same: the
-- turret prototypes by name with their weapon, their damage and their health.
function rules.turrets()
  if not prototypes or not prototypes.get_entity_filtered then return end
  local filters,rows={},{}
  for i,kind in ipairs(weapons.turrets) do filters[i]={filter='type',type=kind} end
  for name,p in pairs(prototypes.get_entity_filtered(filters)) do
    local a=p.attack_parameters
    rows[name]={weapons.profile(p),a and a.damage_modifier or 0,p.get_max_health()}
  end
  return hash(flatten(rows))
end

-- Preserve the witnessed objective and its date while its surroundings are
-- unknown under the new rules. The same dated card can also be in transit.
local function retained_card(card)
  if not card or card.alarm then return card end
  if card.name and card.kind~='unknown' and prototypes and prototypes.entity and not prototypes.entity[card.name] then return end
  card.front,card.risk,card.guns,card.weak_point=nil,nil,nil,nil
  return card
end

local function forget_shooter(danger)
  if danger then danger.source_class,danger.turret_seen=nil,nil end
end

function rules.install(next_profile,existing)
  local prior=storage.fed_compatibility
  storage.fed_compatibility=next_profile
  if (not prior and not existing) or (prior and prior.signature==next_profile.signature) then return false end
  storage.fed_generation=(storage.fed_generation or 0)+1
  storage.fed_brood_trials=nil
  storage.fed_brood_observations=nil
  storage.fed_turret_fire=nil
  local combat=storage.fed_combat
  local previous=prior and prior.signature or 'legacy'
  for _,m in pairs(storage.fed_colonies and storage.fed_colonies.missions or {}) do
    m.legacy_profile=m.legacy_profile or previous
    -- A question of 0.20 about the casualties of the convoy.
    m.casualties,m.casualty_answered,m.casualty_retry,m.generation=nil,nil,nil,nil
  end
  if combat then
    combat.proposed,combat.awaiting_plan,combat.liquid_waits=nil,nil,nil
    combat.origin_reports,combat.new_origin=nil,nil
    for _,group in ipairs{combat.operations or {},combat.missions or {}} do
      for _,op in pairs(group) do
        op.legacy_profile=op.legacy_profile or previous
        if op.battle then
          op.battle.source_class,op.battle.source_name,op.battle.turret_seen=nil,nil,nil
        end
        forget_shooter(op.known_danger)
        local notes,spec=op.field_notes,op.spec
        if notes then
          local kept={}
          for _,card in ipairs(notes.cards) do kept[#kept+1]=retained_card(card) end
          notes.cards=kept
          notes.approach,notes.changes=nil,nil
          notes.defenses,notes.weak_points={},nil
          local way=notes.trail or notes.caution
          if way then trail.forget_reaches(way) end
        end
        if spec then
          spec.payload=retained_card(spec.payload)
          spec.approach=nil
          if spec.front then spec.front='unknown' end
        end
      end
    end
    -- Preserve the sighting and its age. A removed prototype cannot be a target.
    -- Weak points and dated defense sightings were measured with the old
    -- weapon reaches, and the repair and fire rates of their classes with the
    -- old weapons; lost routes are only headings and stay, and so do the traps
    -- unless the turrets themselves changed. Hits still carried
    -- home by a 0.20 combat-mod save belong to the old profile.
    for _,book in ipairs(bases.books(combat)) do
      forget_shooter(book.danger)
      book.routes,book.approved,book.industry,book.opening,book.returning_hits=nil,nil,nil,nil,nil
      book.weak_points,book.defenses=nil,{}
      book.repair,book.fire=nil,nil
      if not prior or not prior.turrets or prior.turrets~=next_profile.turrets then book.traps,book.lost_ways=nil,nil end
      for i=#book.cards,1,-1 do
        if not retained_card(book.cards[i]) then table.remove(book.cards,i) end
      end
    end
  end
  for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    if wave.notes then wave.notes.repair,wave.notes.fire={},nil end
  end
  return true
end

function rules.memory_sector(sector,front,scope)
  if not sector then return nil end
  local profile=scope or (storage and storage.fed_compatibility and storage.fed_compatibility.signature)
  if not profile or profile=='legacy' then return sector end
  return sector..'/'..profile..(front and ':'..hash(front) or '')
end
return rules
