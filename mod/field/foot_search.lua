local contacts=require('field.contact_map')
local groups=require('field.recruitment')
local search={}

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

function search.observe(op,witness,event)
  local attacker=event.cause
  if op.kind~='objective' or op.phase~='objective' or op.foot_searched or
      not (attacker and attacker.valid and attacker.type=='character' and op.recruits and
        op.recruits[witness.unit_number] and witness.commandable and witness.commandable.parent_group==op.group) then return end
  if (event.force and event.force~=attacker.force) or not contacts.hostile(witness,attacker) or
      distance(witness.position,attacker.position)>math.min(36,witness.prototype.vision_distance or 30)^2 then return end
  local player=attacker.player
  if not player or not player.connected or player.controller_type~=defines.controllers.character or
      player.character~=attacker or attacker.vehicle then return end
  -- No character or player handle leaves the damage event.
  op.foot_contact={point={x=attacker.position.x,y=attacker.position.y},seen=event.tick,witness=witness,
    id='foot-search:'..attacker.unit_number}
end

local function eligible(op,tick)
  local c=op.foot_contact
  if not c then return false end
  if op.phase=='foot_search' then
    if tick>=c.deadline then return false end
  elseif op.phase~='objective' or op.foot_searched or tick-c.seen>90 then return false end
  if not groups.owned(op) or not (c.witness.valid and c.witness.health>0 and
      c.witness.commandable and c.witness.commandable.parent_group==op.group and
      op.recruits[c.witness.unit_number]) then return false end
  local range=distance(c.witness.position,c.point)
  if range<=4^2 or range>math.min(36,c.witness.prototype.vision_distance or 30)^2 then return false end
  for _,member in ipairs(op.group.members) do
    if not op.recruits[member.unit_number] then return false end
  end
  return true
end

function search.option(op,tick,rules)
  local c=op.foot_contact
  if not c then return end
  if not eligible(op,tick) then op.foot_contact=nil return end
  return {phase='foot_search',id=c.id,point=c.point,duration=math.floor(rules.chase_ticks/2),
    label='Check the last spot where the engineer fired, then resume the raid'}
end

function search.select(op,choice,tick)
  if not eligible(op,tick) or op.foot_contact.point~=choice.point then return false end
  op.foot_contact.deadline=tick+choice.duration
  op.foot_searched,op.paid_only=true,true
  return true
end

return search
