-- Recovers a Director party whose own group command failed or was deleted:
-- a mission, an operation (a recall included), a stagger reserve or an
-- escort. The state lives in the party table, keyed by the order it repeats.
local battle=require('field.battle')
local funnel=require('field.funnel')
local limits=require('field.command_limits')
local retry={}

local REISSUES,SPACING=limits.reissues,limits.spacing

-- A failure belongs to the order the party holds now: the same walk point,
-- or the same attack target for an order without one.
local function same_order(state,party)
  local p,q=party.command_point,state.point
  if p or q then return p and q and math.abs(p.x-q.x)<.01 and math.abs(p.y-q.y)<.01 or false end
  return state.target_id==party.target_id
end

-- A stagger reserve is indexed nowhere; its unique group id names at most one.
local function party_of(s,id)
  local trip=s.missions and s.missions[id]
  if trip then return trip,trip.spec.kind end
  local op=s.operations[id]
  if op then return op,op.kind end
  local parent=s.escort_parents and s.operations[s.escort_parents[id]]
  local rescue=parent and parent.battle and parent.battle.rescue
  if rescue and rescue.id==id then return rescue,parent.kind end
  for _,owner in pairs(s.operations) do
    local reserve=owner.battle and owner.battle.reserve
    if reserve and reserve.id==id then return reserve,owner.kind end
  end
end

-- Factorio clears the group's command before firing this event. A group that
-- already holds a newer command reports an order it replaced, not its own.
function retry.on_completed(event)
  battle.command_completed(event)
  local s=storage.fed_combat
  if not s or event.was_distracted then return end
  local party,kind=party_of(s,event.unit_number)
  local g=party and party.group
  if not (g and g.valid and g.unique_id==party.id and g.is_script_driven and not g.parent_group and not g.command) then return end
  local result=event.result
  if result==defines.behavior_result.success then
    party.retry=nil
    if party.command_point and not party.home_interrupted then party.walk_completed=true end
  elseif result==defines.behavior_result.fail or result==defines.behavior_result.deleted then
    retry.failed(party,kind,event.tick)
  end
end

-- The party's current order failed at the tick: a failed or deleted command,
-- or a group the engine dissolved around a living scout.
function retry.failed(party,kind,tick)
  party.walk_completed=nil
  local state=party.retry
  if not (state and same_order(state,party)) then
    local p=party.command_point
    state={point=p and {x=p.x,y=p.y},target_id=not p and party.target_id or nil,reissues=0,kind=kind}
    party.retry=state
  end
  state.failed_at=tick
  funnel.count('command_failures',1,kind)
end

-- A new order, given by any path but the re-issue, starts with no failures.
function retry.forget(party)
  party.retry=nil
end

-- True while the party's current order failed and waits for its re-issue.
function retry.pending(party)
  local state=party.retry
  return state~=nil and state.failed_at~=nil and same_order(state,party)
end

-- Gives a failed order again through reissue(party) -> boolean, at least 60
-- ticks after the failure and at most twice. Returns "reissued", or
-- "exhausted" once when the order cannot be given again or failed after its
-- second re-issue; the caller then decides the party's next step.
function retry.update(party,tick,reissue)
  local state=party.retry
  if not state then return end
  if not same_order(state,party) then party.retry=nil return end
  if not state.failed_at then return end
  if state.reissues>=REISSUES then party.retry=nil return 'exhausted' end
  if tick-state.failed_at<SPACING then return end
  if not reissue(party) then party.retry=nil return 'exhausted' end
  state.failed_at,state.reissues=nil,state.reissues+1
  funnel.count('command_reissues',1,state.kind)
  return 'reissued'
end

return retry
