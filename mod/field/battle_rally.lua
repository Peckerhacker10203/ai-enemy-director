local battle=require("field.battle")
local groups=require("field.recruitment")
local bridge=require("inference.map_session")
local rally={}

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

function rally.compatible(a,b)
  return a and b and a.model and b.model and a.kind=="objective" and b.kind=="objective" and
    a.group.valid and b.group.valid and a.nest~=b.nest and a.objective_id~=b.objective_id and a.group.surface==b.group.surface and
    a.objective.valid and b.objective.valid and distance(a.destination,b.destination)<=40^2
end

local function available(op,tick)
  return op.model and op.phase=="objective" and groups.owned(op) and
    (not op.battle or (tick>=(op.battle.rally_retry or 0) and not
      (op.battle.corridor and op.battle.corridor.lead))) and op.objective.valid
end

local function stop(s,tick,recall)
  local r=s.rally
  for _,id in ipairs(r.ids) do
    local op=s.operations[id]
    if op and op.battle then
      op.battle.rally_point=nil
      op.battle.rally_retry=tick+1200
      if r.gather and (recall==true or (type(recall)=="table" and recall[id])) then
        op.battle.recall=true
        battle.recall_window(op,tick)
      end
    end
  end
  bridge.cancel("operation","rally")
  s.rally=nil
end

-- Both fronts already paid separate recruitment costs. Each waits at an
-- observable waypoint on its own approach, never at an unseen remote rally.
local function waypoint(op)
  local scout=groups.scout(op)
  if not scout then return end
  local p,q=scout.position,op.destination
  local dx,dy=q.x-p.x,q.y-p.y
  local n=math.sqrt(dx*dx+dy*dy)
  local step=math.min(12,math.max(0,n-8),scout.prototype.vision_distance or 30)
  local dest={x=p.x+dx/math.max(n,1)*step,y=p.y+dy/math.max(n,1)*step}
  if scout.surface.entity_prototype_collides(scout.name,dest,false) then return end
  return dest
end

local function begin(s,tick,rules,link)
  if rules.front_limit<2 or tick%120~=0 then return end
  local ids={}
  for id,op in pairs(s.operations) do if available(op,tick) then ids[#ids+1]=id end end
  table.sort(ids)
  for i=1,#ids-1 do
    local lead=s.operations[ids[i]]
    local point=waypoint(lead)
    if point then
      local ids_in_rally,points={lead.id},{[lead.id]=point}
      for j=i+1,#ids do
        local op=s.operations[ids[j]]
        local allied=true
        for _,id in ipairs(ids_in_rally) do
          if not rally.compatible(s.operations[id],op) then allied=false break end
        end
        local dest=allied and waypoint(op)
        if dest then
          ids_in_rally[#ids_in_rally+1]=op.id
          points[op.id]=dest
          if #ids_in_rally>=math.min(3,rules.front_limit) then break end
        end
      end
      if #ids_in_rally>=2 and bridge.request("operation","rally",storage.fed_generation,tick,150,
          #ids_in_rally.." paid groups from distinct nests approach the same outpost. Coordinate their arrival?",
          {{id="gather",label="Gather before a joint advance"},{id="separate",label="Continue independently"}},lead.sector) then
        local costs={}
        for _,id in ipairs(ids_in_rally) do costs[id]=s.operations[id].cost end
        s.rally={ids=ids_in_rally,points=points,costs=costs,expires=tick+150,session=link.session,generation=storage.fed_generation}
        return
      end
    end
  end
end

local function ready_groups(s,r,tick)
  local ready,rows={},{}
  local arrivals,paid,hurt,hits,last_hit=0,0,0,0
  local sector
  for _,id in ipairs(r.ids) do
    local op=s.operations[id]
    paid=paid+(r.costs[id] or 0)
    if op and op.objective.valid and groups.owned(op) and op.phase=="rally" then
      local count,alive,wounds=battle.at_muster(op,r.points[id])
      if count>0 and count>=math.ceil(alive*.75) then
        ready[id]=true
        rows[#rows+1]=string.format("%d/%d at point",count,op.cost)
        sector=sector or op.sector
        arrivals,hurt,hits=arrivals+count,hurt+wounds,hits+(op.hits or 0)
        if op.battle and op.battle.last_hurt then last_hit=math.max(last_hit or 0,op.battle.last_hurt) end
      end
    end
  end
  local message=string.format("%d/%d groups ready. %d/%d paid animals assembled, %d severely hurt, %d goal hits. ",
    #rows,#r.ids,arrivals,paid,hurt,hits)..table.concat(rows,", ")..". "
  if last_hit then message=message..string.format("Last incoming hit %d ticks ago. ",tick-last_hit) end
  if arrivals<=paid/2 or hurt*2>=arrivals then
    message=message.."Most of the force is absent or severely wounded. Preserving survivors is valuable."
  elseif arrivals>=paid*.8 and hurt<=arrivals*.15 then
    message=message.."The attack force is largely intact and can still press its objective."
  end
  return ready,#rows,sector,message
end

-- Without an answer, after a lost operation role or a new host session, the
-- rally resolves as an advance would: combat-ready groups go on and the
-- others are recalled. Only an explicit recall brings every group home.
local function unanswered(s,r,tick)
  local ready=ready_groups(s,r,tick)
  local recall={}
  for _,id in ipairs(r.ids) do recall[id]=not ready[id] or (r.offered~=nil and not r.offered[id]) end
  return recall
end

function rally.update(s,tick,rules)
  local link=storage.fed_link
  local r=s.rally
  if r and not r.ids then
    -- Preserve a rendezvous saved before three-front formations.
    r.ids={r.a,r.b}
    r.points={[r.a]=r.pa,[r.b]=r.pb}
    if r.release then r.offered={[r.a]=true,[r.b]=true} end
  end
  if r and not r.costs then
    -- Preserve a rendezvous saved before it recorded its paid costs.
    r.costs={}
    for _,id in ipairs(r.ids) do r.costs[id]=s.operations[id] and s.operations[id].cost or 0 end
  end
  if not link or not link.roles or link.roles.operation~="ready" then
    if r then stop(s,tick,unanswered(s,r,tick)) end
    return
  end
  if not r then return begin(s,tick,rules,link) end
  if link.session~=r.session then stop(s,tick,unanswered(s,r,tick)) return end
  if storage.fed_generation~=r.generation then
    if not r.gather then stop(s,tick,false) return end
    bridge.cancel("operation","rally")
    r.release,r.generation=nil,storage.fed_generation
  end
  local choice=bridge.take("operation","rally",tick)
  if not r.gather then
    if tick>r.expires then stop(s,tick,false) return end
    if choice=="separate" then bridge.applied("operation") stop(s,tick,false) return end
    for _,id in ipairs(r.ids) do
      local op=s.operations[id]
      if not op or not available(op,tick) then stop(s,tick,false) return end
    end
    if choice=="gather" then
      bridge.applied("operation")
      r.gather,r.expires=true,tick+600
      for _,id in ipairs(r.ids) do
        local op=s.operations[id]
        op.battle=op.battle or {repairs=0}
        op.battle.rally_point=r.points[id]
      end
    end
    return
  end
  local ready,count,sector,message=ready_groups(s,r,tick)
  if r.release then
    if choice=="advance" then
      bridge.applied("operation")
      stop(s,tick,unanswered(s,r,tick))
    elseif choice=="recall" then
      bridge.applied("operation")
      stop(s,tick,true)
    elseif tick>=r.expires then stop(s,tick,unanswered(s,r,tick)) end
  elseif count==#r.ids or tick>=r.expires then
    if count==0 then stop(s,tick,true) return end
    if bridge.request("operation","rally",r.generation,tick,150,message,
        {{id="advance",label="Advance with combat-ready groups to the objective"},
         {id="recall",label="Recall weakened groups to avoid further losses"}},sector) then
      r.release,r.offered,r.expires=true,ready,tick+150
    elseif tick>=r.expires then stop(s,tick,unanswered(s,r,tick)) end
  end
end

return rally
