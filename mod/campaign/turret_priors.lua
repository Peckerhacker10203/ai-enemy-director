-- Turret damage priors (spec 5.2.14 point 4, ruling T19-priors), built at
-- data-final-fixes into the fed-turret-priors mod-data. The runtime exposes
-- the damage of an ammo turret's magazines, but not reliably the damage a
-- turret deals through its own ammunition by beam, stream or chain: the
-- laser turret's beam, the flamethrower turret's fire stream, the Tesla
-- turret's lightning. This table reads it from data.raw once, after every
-- other mod's data stage, so every machine builds the same table from the
-- same prototypes.
--
-- * Which turrets: every turret, electric-turret and fluid-turret whose
--   attack parameters carry their own ammunition (ammo_type). Ammo turrets
--   take their damage from magazines and are not listed.
-- * One shot: the damage effects its ammunition's action reaches, through
--   nested results and the carriers its deliveries name (projectile and
--   artillery projectile action and final action, a stream's initial action
--   and action, a beam's action, a chain's action, a delayed trigger's
--   action), at most 6 levels deep, each carrier once. Each damage effect
--   counts once per shot against the target it hits: an area or a chain
--   that also hits other members is not multiplied, and stickers and fire
--   left on the ground are not counted. A beam whose action the engine
--   triggers automatically hits once per damage interval of its duration;
--   otherwise once per shot.
-- * Modifiers: the attack's damage_modifier, and a fluid turret's first
--   fluid's damage_modifier. Quality is ignored: the prior is the normal
--   quality's.
--
-- Shape: {turrets={[name]={hits={{amount, type}}, cooldown, category}}};
-- category is the attack's ammo category (nil without one), which the
-- runtime uses for the hostile force's ammo damage modifier.
local priors={depth=6}

local TYPES={'turret','electric-turret','fluid-turret'}
local CARRIERS={projectile={'projectile',{'action','final_action'}},artillery={'artillery-projectile',{'action','final_action'}},
  stream={'stream',{'initial_action','action'}},beam={'beam',{'action'}},chain={'chain-active-trigger',{'action'}},
  delayed={'delayed-active-trigger',{'action'}}}
local NAMES={projectile='projectile',artillery='projectile',stream='stream',beam='beam',chain='chain',delayed='delayed_trigger'}

-- A data-stage field that holds one item or an array of them, as an array.
local function list(x)
  if x==nil then return {} end
  if x[1]==nil then return {x} end
  return x
end

-- The shots a beam delivery deals: one per damage interval of its duration
-- when its action triggers automatically, else one.
local function shots(beam,delivery)
  if not (beam.action_triggered_automatically and beam.damage_interval and delivery.duration) then return 1 end
  return math.max(1,math.floor(delivery.duration/beam.damage_interval))
end

local walk
local function effects(raw,items,hits,visited,depth,times)
  for _,effect in ipairs(list(items)) do
    if effect.type=='damage' and effect.damage then
      hits[#hits+1]={amount=effect.damage.amount*times,type=effect.damage.type}
    elseif effect.type=='nested-result' then walk(raw,effect.action,hits,visited,depth+1,times) end
  end
end

-- The damage hits the trigger reaches, times the shot count, into hits.
walk=function(raw,trigger,hits,visited,depth,times)
  if trigger==nil or depth>priors.depth then return end
  for _,item in ipairs(list(trigger)) do
    for _,delivery in ipairs(list(item.action_delivery)) do
      effects(raw,delivery.target_effects,hits,visited,depth,times)
      local carrier=CARRIERS[delivery.type]
      local name=carrier and delivery[NAMES[delivery.type]]
      local proto=name and not visited[name] and raw[carrier[1]] and raw[carrier[1]][name]
      if proto then
        visited[name]=true
        local n=delivery.type=='beam' and times*shots(proto,delivery) or times
        for _,field in ipairs(carrier[2]) do walk(raw,proto[field],hits,visited,depth+1,n) end
      end
    end
  end
end

-- The prior of one turret prototype, or nil when its own ammunition deals
-- no damage the walk finds.
local function prior(raw,turret)
  local a=turret.attack_parameters
  if not (a and a.ammo_type and a.cooldown and a.cooldown>0) then return end
  local hits={}
  walk(raw,a.ammo_type.action,hits,{},0,1)
  if #hits==0 then return end
  local fluid=turret.type=='fluid-turret' and a.fluids and a.fluids[1]
  local factor=(a.damage_modifier or 1)*(fluid and fluid.damage_modifier or 1)
  for _,hit in ipairs(hits) do hit.amount=hit.amount*factor end
  return {hits=hits,cooldown=a.cooldown,category=a.ammo_category or (a.ammo_categories and a.ammo_categories[1])}
end

-- The fed-turret-priors data from the final data.raw.
function priors.build(raw)
  local turrets={}
  for _,kind in ipairs(TYPES) do
    for name,turret in pairs(raw[kind] or {}) do turrets[name]=prior(raw,turret) end
  end
  return {turrets=turrets}
end

return priors
