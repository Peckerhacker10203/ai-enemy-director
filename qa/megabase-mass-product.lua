-- Injected only into an extracted private QA package. The shipped mod has no
-- scenario controls. These calls exercise the same recruiter, ledger, muster
-- and field orders as an ordinary paid objective on this save.
local combat=require('field.engagements')
local fronts=require('campaign.front_recruits')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local contacts=require('field.contact_map')
local mobilization=require('campaign.mobilization')
local bridge=require('inference.map_session')
local groups=require('field.recruitment')
local orders=require('field.squad_orders')
local planner=require('campaign.operation_planner')
local function rules()
  local r=budget.rules(map_rules.get())
  r.model_missions=true
  return r
end
remote.add_interface('megabase-qa',{
  arm=function()
    local bank=storage.fed_director
    bank.next_wave=game.tick+36000
    return not next(bank.booked)
  end,
  seed=function(n)
    local bank=storage.fed_director
    bank.credits,bank.maturity,bank.income_tick=n*60,100,game.tick
    bank.grace_until,bank.next_wave=game.tick,game.tick
    return bank.spent
  end,
  stage=function(site,mode,release)
    local s,bank,t=combat.state(),storage.fed_director,game.tick
    local r=rules()
    for _,nest in ipairs(site.donors) do combat.on_spawned{spawner=nest} end
    assert(contacts.at_nest(site.nest,site.target),'original target outside origin sight: '..serpent.line{
      origin=site.nest.position,target=site.target.position,hp=site.target.health,destructible=site.target.destructible,
      friend=site.nest.force.get_friend(site.target.force),cease_fire=site.nest.force.get_cease_fire(site.target.force)})
    local offer,gate=budget.offer(bank,r,t,table_size(bank.booked),combat.has_alarm(t))
    r.recruit_limit=r.recruit_max
    local capacity,units=fronts.capacity(s,site.nest,site.target,t,offer or r,{})
    if mode=='free' then
      if offer then mobilization.observe(storage.fed_link,site.nest,site.target,units,t,storage.fed_generation,
        contacts.front_key(site.nest,site.target)) end
      -- Start the first bounded planner sweep on the newly stocked perimeter.
      -- All target scoring and the final choice remain with the live director.
      if site.first then s.offer=s.index[site.nest.unit_number] end
      local strength,parts
      if offer and storage.fed_link.mobilization then
        local rows={}
        for i,row in ipairs(storage.fed_link.mobilization.areas) do rows[i]=row end
        strength,parts=mobilization.capacity({session=storage.fed_link.session,mobilization={
          session=storage.fed_link.session,generation=storage.fed_generation,areas=rows}},offer,t,storage.fed_generation)
      end
      if site.last and offer then
        assert(t%60==0,'free draft must use the ordinary operation schedule')
        -- The normal tick handler already ran behind the setup gate on this
        -- tick. Resume that one draft after every physical site exists.
        -- The host sends the reply; the ordinary control loop rechecks it.
        local id=planner.model_operation(offer,t,map_rules.get(),gate)
        assert(not id,'a preceding decision consumed the setup draft')
      end
      return {capacity=capacity,gate=gate,mobilizable=strength,parts=parts}
    end
    assert(offer and not offer.defense_only,'no lawful offensive booking: '..tostring(gate))
    assert(offer.recruit_limit>=60 and capacity>=60,'insufficient legal recruits or credit: '..capacity)
    local id,n=combat.launch(s,offer,t,site.nest,site.target,'objective',true,60)
    assert(n==60 and budget.book(bank,id,n,t,offer),'controlled departure failed real admission')
    local op=s.operations[id]
    local assembly_point=op.battle.muster.point
    if site.rally then
      assert((op.scout.position.x-site.rally.x)^2+(op.scout.position.y-site.rally.y)^2 <=
        math.min(36,op.scout.prototype.vision_distance or 30)^2,'rear rally beyond paid scout sight')
      op.battle.muster,op.battle.rally_point=nil,site.rally
      local options=orders.candidates(op,op.scout,t,offer)
      assert(orders.apply_order(op,op.generation+1,options,'rally',t),'rear rally order rejected')
      storage.qa_mass_rallies=storage.qa_mass_rallies or {}
      storage.qa_mass_rallies[id]=release
    else op.battle.muster.release_after=release end
    bridge.assign(id,{order='megabase-qa',source='qa-controlled',selected='raid:'..site.nest.unit_number..':'..site.target.unit_number},t)
    bridge.booked(id,n,t)
    return {capacity=capacity,id=id,paid=n,next_tick=bank.next_wave,assembly_point=assembly_point}
  end,
  owns=function(id,unit)
    local op=storage.fed_combat.operations[id]
    return op~=nil and not op.primary_end and storage.fed_director.booked[id]~=nil and groups.owned(op) and
      unit.valid and unit.commandable and unit.commandable.parent_group==op.group
  end,
  sample=function()
    local s,bank=storage.fed_combat,storage.fed_director
    local result={groups={},offers={},spent=bank.spent}
    for id,release in pairs(storage.qa_mass_rallies or {}) do
      if game.tick>=release then
        local op=s and s.operations[id]
        if op and op.battle then op.battle.rally_point=nil end
        storage.qa_mass_rallies[id]=nil
      end
    end
    for id,op in pairs(s and s.operations or {}) do
      if bank.booked[id] and op.model and not op.primary_end and op.kind=='objective' and groups.owned(op) then
        local members={}
        for _,unit in ipairs(op.group.members) do
          if unit.valid and unit.health>0 and op.recruits[unit.unit_number] and unit.commandable.parent_group==op.group then
            members[#members+1]=unit.unit_number
          end
        end
        result.groups[#result.groups+1]={id=id,nest=op.nest.valid and op.nest.unit_number,goal=op.objective_id,
          objective=op.objective.valid and op.objective,started=op.started,paid=op.cost,members=members,
          phase=op.phase,hits=op.hits,damage=op.damage,deaths=op.deaths}
      end
    end
    local pending=storage.fed_link.pending['operation:front']
    if pending then
      for _,v in ipairs(s and s.proposed or {}) do
        if pending.options[v.id] then
          local size=v.kind=='objective' and (v.capacity or 0) or 0
          local count=v.legs and #v.legs or (v.kind=='objective' and 1 or 0)
          for _,leg in ipairs(v.legs or {}) do size=size+leg.count end
          result.offers[#result.offers+1]={request=pending.request,tick=pending.tick,id=v.id,animals=size,fronts=count}
        end
      end
    end
    return result
  end,
})
