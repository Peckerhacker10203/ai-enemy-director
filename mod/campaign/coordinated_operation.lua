local combat=require("field.engagements")
local mobilization=require("campaign.mobilization")
local directives=require("campaign.directives")
local groups=require("field.recruitment")
local contacts=require("field.contact_map")
local budget=require("campaign.wave_budget")
local session=require("inference.map_session")
local joint={}

function joint.option(legs)
  if not legs or #legs<2 then return end
  local size=legs[1].count
  return {kind="joint",id="joint:"..#legs..":"..size,nest=legs[1].nest,legs=legs,
    label=string.format("Joint offensive: attack %d distinct objectives, %d units each (%d total)",#legs,size,size*#legs)}
end

function joint.brief(v,rules)
  local bank=storage.fed_director
  local targets={}
  for _,leg in ipairs(v.legs) do
    targets[#targets+1]=string.format("%s %d HP at %s",leg.target.name:sub(1,32),
      math.ceil(leg.target.health),contacts.sector(leg.target.position):sub(8))
  end
  local goal=rules.difficulty=="nightmare" and
    "Nightmare objective: apply simultaneous pressure to confirmed fronts when all garrisons are covered." or
    "Hard objective: preserve reserves while judging whether another assault is worth its cost."
  return string.format("Bank %d/%d. %s No nest alarm. %d distinct groups of %d are ready after keeping local guards. "..
    "Joint cost %d. Confirmed objectives: %s.",bank.credits,budget.cap(bank,rules),goal,#v.legs,v.legs[1].count,
    #v.legs*v.legs[1].count,table.concat(targets,", "))
end

local function funded(legs,offer)
  local cost=0
  for _,leg in ipairs(legs) do cost=cost+leg.count end
  return offer and not offer.defense_only and #legs<=offer.free_fronts and legs[1].count<=offer.recruit_limit
    and cost<=offer.bank_room and cost<=storage.fed_director.credits
end

function joint.ready(s,legs,offer,tick)
  return funded(legs,offer) and not combat.has_alarm(tick) and
    not directives.hold(storage.fed_link,nil,'objective',storage.fed_director.credits,tick,storage.fed_generation)
    and mobilization.confirm(legs,s,tick,offer)
end

local function release(s,order,after)
  for _,id in ipairs(order.issued) do
    local op=s.operations[id]
    local muster=op and op.battle and op.battle.muster
    if muster then muster.release_after=after end
  end
  s.joint=nil
end

-- Return a single ordinary launch to control.lua. Its existing ledger books
-- the actual group in this tick and dictates when the next departure is legal.
function joint.advance(s,offer,tick)
  local order=s.joint
  local link,bank=storage.fed_link,storage.fed_director
  local valid=link.session==order.session and link.roles and link.roles.operation=="ready"
    and storage.fed_generation==order.generation and tick<=order.deadline and not combat.has_alarm(tick)
    and bank.credits>=#order.legs*order.legs[1].count
  for _,leg in ipairs(order.legs) do
    if not contacts.is_nest(leg.nest) or not leg.nest.active or not contacts.is_objective(leg.target)
      or not contacts.at_nest(leg.nest,leg.target) then valid=false break end
  end
  for _,id in ipairs(order.issued) do
    local op=s.operations[id]
    if not op or not op.objective.valid or not groups.owned(op) then valid=false break end
  end
  if not valid then release(s,order,nil) return end
  if not offer and tick<bank.next_wave then return end
  if not joint.ready(s,order.legs,offer,tick) then release(s,order,nil) return end
  local leg=order.legs[1]
  local rules={}
  for k,v in pairs(offer) do rules[k]=v end
  rules.recruit_limit,rules.joint_roster=leg.count,leg.roster
  local id,count=combat.launch(s,rules,tick,leg.nest,leg.target,"objective",true,leg.count)
  if not id then release(s,order,nil) return end
  local op=s.operations[id]
  op.joint_order=order.id
  session.assign(id,order.campaign,tick,leg.front)
  order.issued[#order.issued+1]=id
  table.remove(order.legs,1)
  if #order.legs==0 then release(s,order,tick+90)
  else op.battle.muster.release_after=order.deadline+90 end
  return id,count
end

function joint.accept(s,v,offer,tick,campaign)
  s.joint={legs=v.legs,issued={},id="joint:"..storage.fed_generation..":"..tick,
    session=storage.fed_link.session,generation=storage.fed_generation,deadline=tick+900,campaign=campaign}
  return joint.advance(s,offer,tick)
end

return joint
