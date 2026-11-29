-- Profile keys isolate observations and host lessons across mod/setting changes.
local bases=require('field.bases')
local rules={}
-- 0.7.3 saves already use this value in their combat and Mother Brain memory keys.
-- Advance it when Director changes the rules that interpret those observations.
local director_rules_revision='0.7.3'
local partners={RampantArsenalFork=true,['combat-mechanics-overhaul']=true,bobwarfare=true,
  bobvehicleequipment=true,['alien-module']=true}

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
  local rows,integrations={},{}
  for name,version in pairs(active or {}) do
    local revision=name=='factorio-enemy-director' and director_rules_revision or version
    rows[#rows+1]='mod/'..name..'='..revision
    if partners[name] then integrations[name]=version end
  end
  for name,setting in pairs(startup or {}) do
    -- Older saves have no hatching key. Both neutral presets still use
    -- exactly the prototype values that produced their existing lessons.
    local neutral_hatching=name=='fed-native-hatching' and (setting.value=='map-default' or setting.value=='medium')
    if not neutral_hatching then rows[#rows+1]='setting/'..name..'='..flatten(setting.value) end
  end
  table.sort(rows)
  return {signature='p1-'..hash(table.concat(rows,'\n')), integrations=integrations}
end

-- Preserve the witnessed objective and its date while its surroundings are
-- unknown under the new rules. The same dated card can also be in transit.
local function retained_card(card)
  if not card or card.alarm then return card end
  if card.name and card.kind~='unknown' and prototypes and prototypes.entity and not prototypes.entity[card.name] then return end
  card.front,card.risk,card.guns,card.approach_guns=nil,nil,nil,nil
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
  end
  if combat then
    combat.proposed,combat.awaiting_plan,combat.liquid_waits=nil,nil,nil
    combat.origin_reports,combat.new_origin=nil,nil
    for _,group in ipairs{combat.operations or {},combat.missions or {}} do
      for _,op in pairs(group) do
        op.legacy_profile=op.legacy_profile or previous
        if op.trial then op.trial.uncertain=true;op.trial.effects=nil end
        if op.battle then
          op.battle.field_effects,op.battle.last_effect,op.battle.blocked_hit=nil,nil,nil
          op.battle.opening_hit,op.battle.hits,op.battle.nearby_deaths=nil,nil,nil
          op.battle.source_class,op.battle.source_name,op.battle.turret_seen=nil,nil,nil
        end
        forget_shooter(op.known_danger)
        op.terrain_note=nil
        local notes,spec=op.field_notes,op.spec
        if notes then
          local kept={}
          for _,card in ipairs(notes.cards) do kept[#kept+1]=retained_card(card) end
          notes.cards=kept
          notes.approach,notes.invalidated,notes.changes=nil,nil,nil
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
    -- weapon reaches; lost routes are only headings and stay.
    for _,book in ipairs(bases.books(combat)) do
      forget_shooter(book.danger)
      book.routes,book.approved,book.industry,book.opening=nil,nil,nil,nil
      book.weak_points,book.defenses=nil,{}
      for i=#book.cards,1,-1 do
        if not retained_card(book.cards[i]) then table.remove(book.cards,i) end
      end
    end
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
