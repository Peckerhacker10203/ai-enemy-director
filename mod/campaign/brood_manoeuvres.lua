local contacts=require('field.contact_map')
local trials=require('campaign.brood_trials')
local tactics={}

function tactics.distinct_defense(front)
  for _,class in ipairs{'sniper','plasma','cannon','rocket','capsule','repair','acid','lightning','railgun','tesla','artillery'} do
    if contacts.has(front,class) then return true end
  end
  return false
end

-- Two short independent approaches must both fit in the observer's current
-- view. The group takes a new snapshot and checks both legs again on use.
function tactics.routes(scout,target)
  if not (scout and scout.valid and target and target.valid and target.surface==scout.surface) then return end
  local p,q=scout.position,target.position
  local dx,dy=q.x-p.x,q.y-p.y
  local d=math.sqrt(dx*dx+dy*dy)
  if d<10 or d>math.min(36,scout.prototype.vision_distance or 30) then return end
  dx,dy=dx/d,dy/d
  local advance=math.min(9,d*.4)
  local left={x=p.x+dx*advance-dy*6,y=p.y+dy*advance+dx*6}
  local right={x=p.x+dx*advance+dy*6,y=p.y+dy*advance-dx*6}
  if contacts.safe_leg(scout,left) and contacts.safe_leg(scout,right) then return left,right end
end

function tactics.evidenced(branch,effects,nest,target)
  if branch=='breach-reserve' then return effects.blocked or effects.repair end
  if not (effects.line or effects.area or effects.clustered_losses) or not (target and target.valid) then return false end
  local observers=nest.surface.find_entities_filtered{position=nest.position,radius=16,type='unit',force=nest.force,limit=8}
  table.sort(observers,function(a,b) return a.unit_number<b.unit_number end)
  for _,scout in ipairs(observers) do
    if tactics.routes(scout,target) then return true end
  end
  return false
end

function tactics.current(op,scout,tick,rules)
  local b=op.battle
  if b.maneuver==nil then
    local s=storage and storage.fed_brood
    b.maneuver=s and s.maneuver or false
  end
  if not b.maneuver or not rules.experience or (rules.difficulty~='hard' and rules.difficulty~='nightmare')
      or not op.objective.valid or (op.cost or 0)<3 then return end
  local sector=contacts.sector(op.objective.position)
  local front=contacts.front_key(scout,op.objective)
  local effects=trials.effects(sector,front,tick)
  local recent=b.last_effect
  if recent and tick>=recent.seen and tick-recent.seen<=300 then effects[recent.kind]=true end
  if b.maneuver=='stagger' and (effects.area or effects.line or effects.clustered_losses) then return b.maneuver end
  if b.maneuver=='breach-reserve' and (effects.blocked or effects.repair) then return b.maneuver end
end

return tactics
