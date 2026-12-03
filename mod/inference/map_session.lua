-- All simulation changes come from ticks or Factorio-distributed input events.
-- Local variables below affect only host-addressed transport (including on join).
local bridge = {}
local compatibility=require('compat.rules')
local directives=require('campaign.directives')
local world=require("campaign.map_rules")
local kinds=require("campaign.mission_kinds")
local opening, local_boot, last_open = true, nil, nil
-- Keep only recent game observations. Endpoint credentials and chat content
-- never participate in a simulation trace.
local function trace(entry)
  local list=storage.fed_recent_decisions or {}
  storage.fed_recent_decisions=list
  list[#list+1]=entry
  if #list>48 then table.remove(list,1) end
end

-- Keep completed and ongoing missions separate from high-frequency tactic events.
function bridge.assign(group,order,tick,front)
  if not group or not order then return end
  local rows=storage.fed_campaign_orders or {}
  storage.fed_campaign_orders=rows
  if #rows>=64 then
    local oldest=1
    for i,v in ipairs(rows) do if v.finished then oldest=i break end end
    table.remove(rows,oldest)
  end
  rows[#rows+1]={group=tostring(group),order=order.order,plan=order.plan,intent=order.intent,
    source=order.source,selected=order.selected,followed=order.followed,stage=order.stage,tick=tick,front=front}
end

local function assigned(group)
  if not group then return end
  local rows=storage.fed_campaign_orders or {}
  for i=#rows,1,-1 do
    local row=rows[i]
    if row.group==tostring(group) and not row.finished then return row end
  end
end

-- A party re-formed under a new group keeps its campaign order.
function bridge.regroup(old,new)
  local row=assigned(old)
  if row then row.group=tostring(new) end
end

function bridge.booked(group,count,tick)
  local row=assigned(group)
  if row then row.departure,row.recruits=tick,count end
  trace{event='departure',group=tostring(group),tick=tick,recruits=count,
    order=row and row.order,plan=row and row.plan,chosen=row and row.selected}
end

-- Count synchronized game events only. Local UDP sends can differ on a joining peer.
local function count(role,field)
  local all=storage.fed_decision_counts or {}
  storage.fed_decision_counts=all
  local row=all[role] or {}
  all[role]=row
  row[field]=(row[field] or 0)+1
  return row
end

function bridge.applied(role)
  count(role,'applied')
end

-- The questions the Director asks through campaign.wave_decisions (spec
-- 5.2.13) use groups '<kind>:<subject>' of these kinds; no other request
-- does. Per kind it counts how many were asked, answered in time, decided by
-- default and answered late.
local QUESTIONS={wave=true,mix=true,plan=true,breach=true}
local function question(group)
  local kind=group:match('^(%l+):')
  return QUESTIONS[kind] and kind or nil
end

function bridge.tally(kind,field)
  local all=storage.fed_decision_counts or {}
  storage.fed_decision_counts=all
  local kinds=all.questions or {}
  all.questions=kinds
  local row=kinds[kind] or {}
  kinds[kind]=row
  row[field]=(row[field] or 0)+1
end

-- The kind's counts: {asked=, answered=, defaulted=, late=}.
function bridge.tallies(kind)
  local all=storage.fed_decision_counts
  local row=all and all.questions and all.questions[kind] or {}
  return {asked=row.asked or 0,answered=row.answered or 0,defaulted=row.defaulted or 0,late=row.late or 0}
end

local function abandon(pending)
  for key in pairs(pending) do count(key:match('^[^:]+'),'cancelled') end
end

local function id(value)
  return type(value) == "string" and #value > 0 and #value <= 96 and value:match("^[%w_.:%-]+$")
end

function bridge.init()
  if not storage.fed_link then
    storage.fed_link={world="new", checkpoint="root", seq=0, outbox={}, pending={}, status="waiting", profiles={}}
  end
  storage.fed_link.host_port=settings.global["fed-host-port"].value
  storage.fed_link.game_port=settings.global["fed-game-port"].value
end

local function address()
  if game.is_multiplayer() then return 0 end
  local player = game.connected_players[1]
  return player and player.index
end

-- Use the synchronized server console on the older engine releases. Server UDP
-- input is validated with Factorio 2.1.25 and enabled from that patch onward.
local base_version = script and script.active_mods and script.active_mods.base or ""
local patch_21 = tonumber(base_version:match("^2%.1%.(%d+)$"))
local needs_console = base_version:match("^2%.0%.") ~= nil or (patch_21 ~= nil and patch_21 < 25)
function bridge.console_input()
  return needs_console and game.is_multiplayer()
end

local function send(packet)
  local index = address()
  if index == nil then return end
  packet.v = 1
  local data = helpers.table_to_json(packet)
  if #data <= 1200 then helpers.send_udp(storage.fed_link.host_port,data,index) end
end

local function forget_plans(s)
  s.plan,s.last_plan,s.plan_sector,s.plan_purchases=nil,nil,nil,nil
  s.assessments=nil
  s.front_changes,s.plan_reference=nil,nil
end

function bridge.reset(notify)
  local s = storage.fed_link
  if not s then return end
  if notify and s.session then send{kind="bye",world=s.world,boot=s.boot,session=s.session} end
  if s.session then s.retired=s.session end
  abandon(s.pending)
  s.pending, s.roles, s.session, s.boot, s.status, s.brainStatus = {}, nil, nil, nil, "waiting", nil
  s.brainDetail=nil
  s.median_ms,s.closed=nil,nil
  s.ticket=nil
  s.last_reply,s.last_packet=nil,nil
  forget_plans(s)
  s.reset_tick = game.tick
  opening, local_boot, last_open = true,nil,nil
end

function bridge.rules_changed()
  local s=storage.fed_link
  abandon(s.pending)
  s.pending={}
  forget_plans(s)
  if opening then local_boot,last_open=nil,nil end
end

local function heartbeat(s, tick, options, boot, fresh, probe, challenge)
  send{kind="hello",world=s.world, boot=boot, open=fresh, session=s.session,
    checkpoint=s.checkpoint,brain=options.brain,experience=options.experience,images=options.images,
    replyPort=s.game_port,replyTransport=bridge.console_input() and "rcon" or nil,
    tick=tick,probe=probe,challenge=challenge}
end

function bridge.probe(options)
  local s=storage.fed_link
  local boot=opening and local_boot or s.boot
  if boot and s.host_port~=s.game_port then heartbeat(s,game.tick,options,boot,opening,true) end
end

-- A reply that arrived within its window counts until its asker reads it:
-- the asker may look only after the window ended, up to 600 ticks later (the
-- longest order of a holding wave). Then it is dropped unread, as a question
-- without a reply is once its window ended.
local KEPT=600
local function lapsed(p,tick) return tick>p.expires+(p.choice and KEPT or 0) end

function bridge.tick(tick, options)
  local s = storage.fed_link
  if s.game_port==s.host_port then s.status="port-conflict" return end
  -- In singleplayer a new runtime unambiguously means loading this save. A
  -- multiplayer peer joining a running game must never change shared state.
  if opening and not local_boot and not game.is_multiplayer() then bridge.reset(false) end
  if opening then
    local_boot = local_boot or ("b:"..tick..":"..storage.fed_generation)
    if not last_open or tick-last_open >= 60 then
      heartbeat(s,tick,options,local_boot,true)
      last_open=tick
    end
  end
  if tick % 120 == 0 and s.boot then
    -- A joining client's local transport state can differ. Persistent
    -- assignments below do not depend on that state.
    if not opening then heartbeat(s,tick,options,s.boot,false) end
  end
  if s.last_packet and tick-s.last_packet>720 then
    abandon(s.pending)
    s.status,s.roles,s.pending,s.plan="waiting",nil,{},nil
  end
  if tick%60==0 then
    for key,p in pairs(s.pending) do
      if lapsed(p,tick) then
        count(key:match('^[^:]+'),'expired')
        s.pending[key]=nil
      end
    end
  end
  local index=address()
  if index ~= nil and not bridge.console_input() then helpers.recv_udp(index) end
  if s.session and s.outbox[1] and tick%60==0 then bridge.flush() end
end

local function role_status(value)
  if value=="ready" or value=="loading" or value=="error" or value=="off" then return value end
  return "unknown"
end
local brain_status={off=true,ready=true,idle=true,planning=true,reviewing=true,busy=true,loading=true,error=true,
  timeout=true,unavailable=true,["unknown-profile"]=true,["invalid-choice"]=true,
  ["invalid-request"]=true,["credentials-unavailable"]=true,["memory-unavailable"]=true}

local brain_details={["response-malformed"]=true,["response-too-large"]=true,["choice-not-offered"]=true,
  ["response-truncated"]=true,["response-refused"]=true,["network-error"]=true,
  ["credentials-unavailable"]=true,timeout=true,["invalid-request"]=true,busy=true,["stale-front"]=true,canceled=true}

local function boot_tick(s,m,tick)
  if m.world~=s.world or not id(m.boot) then return end
  local start,gen=m.boot:match("^b:(%d+):(%d+)$")
  start=tonumber(start)
  if not start or start>tick then return end
  if m.boot~=s.boot and (tonumber(gen)~=storage.fed_generation or
    start<(s.reset_tick or 0) or (s.boot and start<s.boot_tick)) then return end
  return start
end

-- The host reports its median inference time per role with each reply
-- (medianMs). A reply is a synchronized input, so every peer reads the same
-- value; it holds for the host session that sent it.
local MEDIAN_LIMIT=60000
local function timing(s,m)
  local ms=m.medianMs
  if type(ms)=='number' and ms>0 and ms<=MEDIAN_LIMIT then
    s.median_ms=s.median_ms or {}
    s.median_ms[m.role]=ms
  end
end

-- The role's median inference time last reported by the host, nil before
-- the session's first report.
function bridge.median(role)
  local s=storage.fed_link
  return s and s.median_ms and s.median_ms[role]
end

-- The last 32 questions the Director closed without their answer.
local CLOSED=32
local function closed(s,m)
  for _,c in ipairs(s.closed or {}) do
    if c.request==m.request and c.role==m.role and c.group==m.group then return true end
  end
  return false
end

function bridge.receive(event,from_console)
  if from_console then
    if not bridge.console_input() or event.player_index~=nil then return end
  elseif bridge.console_input() or event.source_port~=storage.fed_link.host_port or event.player_index~=address() then
    return
  end
  if type(event.payload)~="string" or #event.payload>1200 then return end
  local ok,m=pcall(helpers.json_to_table,event.payload)
  if not ok or type(m)~="table" or m.v~=1 then return end
  local s=storage.fed_link
  if m.kind=="challenge" then
    if not boot_tick(s,m,event.tick) or type(m.challenge)~="string" or #m.challenge~=32 or
      not m.challenge:match("^%x+$") then return end
    local renewal=m.expiredSession~=nil
    if renewal then
      if not s.session or m.expiredSession~=s.session or m.boot~=s.boot then return end
    elseif m.boot==s.boot and s.session then
      return
    end
    -- This public ticket comes from a distributed input and is identical on
    -- each peer. Only the machine currently opening the host socket echoes
    -- an open challenge. A delayed HELLO cannot rotate a confirmed session.
    s.ticket={nonce=m.challenge,boot=m.boot,tick=event.tick}
    if (opening and m.boot==local_boot and not renewal) or (not opening and renewal) then
      heartbeat(s,event.tick,world.get(),m.boot,not renewal,nil,m.challenge)
    end
    return
  end
  if m.kind=="ready" or m.kind=="loading" then
    local start=boot_tick(s,m,event.tick)
    if not start or not id(m.session) or m.session==s.retired then return end
    local rotated=m.session~=s.session or m.boot~=s.boot
    if rotated and (not s.ticket or s.ticket.boot~=m.boot or m.challenge~=s.ticket.nonce or
      event.tick-s.ticket.tick>600) then return end
    if s.world=="new" then
      if not id(m.worldId) or m.worldId=="new" then return end
      s.world=m.worldId
    end
    if rotated then
      if s.session then s.retired=s.session end
      abandon(s.pending)
      s.pending,s.ticket,s.median_ms,s.closed={},nil,nil,nil
      forget_plans(s)
    end
    s.boot,s.boot_tick,s.session,s.last_packet=m.boot,start,m.session,event.tick
    s.episode_namespace=m.session
    local roles=type(m.roles)=="table" and m.roles or {}
    s.roles={tactic=role_status(roles.tactic),operation=role_status(roles.operation),brain=role_status(roles.brain)}
    s.model_mode=m.modelMode=='compact' and 'compact' or 'dual'
    s.status=m.status=="degraded" and "degraded" or m.kind
    s.brainStatus=brain_status[m.brainStatus] and m.brainStatus or nil
    local detail=m.brainDetail
    s.brainDetail=type(detail)=="string" and (brain_details[detail] or detail:match("^http%-[1-5]%d%d$")) and detail or nil
    s.profiles={}
    if type(m.profiles)=="table" then
      for _,name in ipairs(m.profiles) do
        if #s.profiles>=12 then break end
        if id(name) and name~="off" then s.profiles[#s.profiles+1]=name end
      end
    end
    if opening and local_boot==m.boot then
      opening=false
      heartbeat(s,event.tick,world.get(),s.boot,false)
    end
    return
  end
  if not s.session or m.session~=s.session or m.world~=s.world then return end
  if m.kind=="ack" then
    local ep=s.outbox[1]
    if ep and ep.id==m.id and ep.checkpoint==m.checkpoint then
      s.checkpoint=ep.checkpoint
      table.remove(s.outbox,1)
    end
  elseif m.kind=="choice" and type(m.group)=="string" and
    (m.role=="tactic" or m.role=="operation" or m.role=="plan") then
    timing(s,m)
    local p=s.pending[m.role..":"..m.group]
    if p and p.request==m.request and p.generation==m.generation and event.tick<=p.expires
      and (not m.tick or m.tick==p.tick) and (not m.expires or m.expires==p.expires)
      and p.rules==storage.fed_generation and p.options[m.option] and not p.choice then
      p.choice=m.option
      local row=count(m.role,'received')
      local recent=row.round_trip_ticks or {}
      row.round_trip_ticks=recent
      if #recent==32 then table.remove(recent,1) end
      recent[#recent+1]=event.tick-p.tick
      s.last_reply=event.tick
    else
      -- A reply to a question the Director asked that decides nothing: after
      -- its default, for a subject that went, out of time or naming an
      -- option it was not offered.
      local kind=question(m.group)
      if kind and ((p and p.request==m.request) or closed(s,m)) then
        count(m.role,'late')
        bridge.tally(kind,'late')
      else
        count(m.role,'rejected_reply')
      end
    end
  end
end

local function next_id(s)
  s.seq=s.seq+1
  return s.session..":"..s.seq
end

local function prefix(value,limit)
  if #value<=limit then return value end
  -- A modded prototype name may use UTF-8. The next byte must start a
  -- character for the resulting substring to remain valid JSON text.
  local next_byte=value:byte(limit+1)
  while limit>0 and next_byte>=128 and next_byte<192 do
    limit=limit-1
    next_byte=value:byte(limit+1)
  end
  return value:sub(1,limit)
end

local function report_text(state,notes,descriptions,limit)
  if descriptions and #descriptions>0 then
    local header=prefix(state,math.min(64,math.floor(limit/3)))
    local each=math.max(2,math.floor((limit-#header)/#descriptions)-2)
    local rows={header}
    for i,description in ipairs(descriptions) do
      local name='F'..i..' '
      local facts={}
      for _,note in ipairs(notes or {}) do
        if note:sub(1,3)==name then facts[#facts+1]=note:sub(4) end
      end
      local width=#facts>0 and math.max(2,math.floor(each/2)) or each
      local line=prefix(description,width)
      if #facts>0 then line=line..' '..prefix(table.concat(facts,' '),math.max(0,each-#line-1)) end
      rows[#rows+1]=line
    end
    return table.concat(rows,'; ')
  end
  return prefix(table.concat({state,table.concat(notes or {},' ')},' '):gsub(' $',''),limit)
end

-- Whether the host session can take a question of the role now.
function bridge.ready(role)
  local s=storage.fed_link
  local brain=s and s.brainStatus
  return s~=nil and s.roles~=nil and s.session~=nil and (role=="plan" or s.roles[role]=="ready") and
    not (role=='plan' and (brain=='off' or brain=='loading' or brain=='unknown-profile' or brain=='credentials-unavailable'))
end

function bridge.request(role, group, generation, tick, lifetime, state, options, sector, grid, evidence, front,fronts,panels,descriptions)
  if not bridge.ready(role) then
    count(role,'not_ready')
    return
  end
  local s=storage.fed_link
  local key=role..":"..group
  local p=s.pending[key]
  if p and p.expires>=tick then count(role,'pending_collision') return end
  if p then s.pending[key]=nil count(role,'expired') end
  -- The host drops a whole question with more than eight options, unanswered.
  if #options>8 then count(role,'too_many') return end
  local allowed, public={},{}
  for i,o in ipairs(options) do
    allowed[o.id]=true
    public[i]={id=o.id,label=prefix(o.label,role=='plan' and 160 or 240)}
  end
  local packet={v=1,kind="observe",session=s.session,world=s.world,group=group,
    role=role,generation=generation,tick=tick,expires=tick+lifetime,request=next_id(s),
    state=report_text(state,evidence,descriptions,650),options=public,sector=compatibility.memory_sector(sector,front),fronts=fronts}
  -- Compact the action labels before deciding whether a secondary visual fits.
  -- F1..F3 and the strategic intent precede optional detail in the text.
  -- Keep the legal choices even when eight long descriptions share one datagram.
  for _,limit in ipairs{72,40} do
    if #helpers.table_to_json(packet)<=1200 then break end
    for _,item in ipairs(public) do item.label=prefix(item.label,limit) end
  end
  local bytes=#helpers.table_to_json(packet)
  if bytes>1200 then
    packet.state=report_text(state,evidence,descriptions,math.max(48,#packet.state-(bytes-1200)))
  end
  if #helpers.table_to_json(packet)>1200 then
    for _,item in ipairs(public) do item.label=prefix(item.label,22) end
    count(role,'short_labels')
  end
  if #helpers.table_to_json(packet)>1200 then count(role,'too_large') return end
  if grid then
    packet.grid,packet.panels=grid,panels
    local overflow=#helpers.table_to_json(packet)-1200
    if overflow>0 then
      local limit=#packet.state-overflow-4
      local original=packet.state
      if descriptions and limit>=48+70*#descriptions then
        packet.state=report_text(state,evidence,descriptions,limit)
      end
      if #helpers.table_to_json(packet)>1200 then
        packet.grid,packet.panels,packet.state=nil,nil,original
        count(role,'omitted_sketch')
      end
    end
  end
  s.pending[key]={request=packet.request,generation=generation,tick=tick,expires=packet.expires,
    rules=storage.fed_generation,options=allowed,sector=sector}
  count(role,'requested')
  if not opening then send(packet) end
  return packet.request
end

function bridge.take(role,group,tick)
  local s=storage.fed_link
  local key=role..":"..group
  local p=s.pending[key]
  if not p then return end
  local late=lapsed(p,tick)
  if late or p.rules~=storage.fed_generation then
    count(role,late and 'expired' or 'cancelled')
    s.pending[key]=nil
    return
  end
  if not p.choice then return end
  local ids={}
  for option in pairs(p.options) do ids[#ids+1]=option end
  table.sort(ids)
  trace{event='choice',tick=tick,observed=p.tick,sector=p.sector,role=role,group=group,options=ids,chosen=p.choice,order=p.request}
  s.pending[key]=nil
  count(role,'taken')
  return p.choice,p.generation
end

-- Whether the question's request is still pending: a map rule change or a
-- new host session drops it (its window is the asker's to judge).
function bridge.waiting(role,group,request)
  local p=storage.fed_link.pending[role..":"..group]
  return p~=nil and p.request==request
end

-- A question the Director no longer waits for (it took the default, or its
-- subject went): its request leaves the pending ones, and a reply to it that
-- still arrives is late.
function bridge.close(role,group,request)
  local s=storage.fed_link
  local key=role..":"..group
  local p=s.pending[key]
  if p and p.request==request then s.pending[key]=nil end
  local list=s.closed or {}
  s.closed=list
  if #list==CLOSED then table.remove(list,1) end
  list[#list+1]={request=request,role=role,group=group}
end

-- The role's reply round trips in milliseconds at the 50th and 95th
-- percentile (nearest rank) over its last 32 replies, from the game ticks
-- of each question and its reply; nil before the first reply.
function bridge.latency(role)
  local all=storage.fed_decision_counts
  local samples=all and all[role] and all[role].round_trip_ticks
  if not samples or #samples==0 then return end
  local ms={}
  for i,ticks in ipairs(samples) do ms[i]=math.floor(ticks*1000/60+0.5) end
  table.sort(ms)
  local function rank(p) return ms[math.max(1,math.ceil(p*#ms))] end
  return {p50=rank(0.5),p95=rank(0.95)}
end

function bridge.cancel(role,group)
  local key=role..":"..group
  if storage.fed_link.pending[key] then count(role,'cancelled') end
  storage.fed_link.pending[key]=nil
end

function bridge.flush()
  local s=storage.fed_link
  local ep=s.outbox[1]
  if not ep or not s.session or opening then return end
  local packet={v=1,kind="episode",world=s.world,session=s.session,id=ep.id,checkpoint=ep.checkpoint,
    parent=ep.parent,sector=ep.sector,outcome=ep.outcome,tick=ep.tick,summary=ep.summary,mission=ep.mission,order=ep.order}
  while #helpers.table_to_json(packet)>1200 and #packet.summary>0 do
    packet.summary=prefix(packet.summary,math.floor(#packet.summary/2))
  end
  send(packet)
end

function bridge.record(sector,outcome,tick,summary,front,scope,group,mission,confirmed_goal)
  summary=prefix(summary,384)
  local s=storage.fed_link
  local row=assigned(group)
  if row then
    row.finished,row.outcome,row.mission=tick,outcome,mission
    front=front or row.front
  end
  directives.outcome(s,sector,mission,outcome,tick,row and row.followed and row.plan,confirmed_goal)
  trace{event='outcome',tick=tick,sector=sector,outcome=outcome,summary=summary,
    group=group and tostring(group),mission=mission,plan=row and row.plan,order=row and row.order}
  if not s.episode_namespace or #s.outbox>=32 then return end
  local tail=s.outbox[#s.outbox]
  local order
  if row then
    order={intent=(row.intent and row.intent:match('^[%w%-]+') or 'independent'),source=row.source or 'local',
      credits=row.recruits}
    if row.intent then order.followed=row.followed end
  end
  s.seq=s.seq+1
  local key=s.episode_namespace..":"..s.seq
  -- The host reviews scouting episodes by the mission name 'scout'; a trail
  -- or an escort is a scout's trip to it. The game keeps the trip's own kind.
  s.outbox[#s.outbox+1]={id=key,checkpoint=key,parent=tail and tail.checkpoint or s.checkpoint,
    sector=compatibility.memory_sector(sector,front,scope),outcome=outcome,tick=tick,summary=summary,
    mission=kinds.follows_trail(mission) and 'scout' or mission,order=order}
  if #s.outbox==1 then bridge.flush() end
end

return bridge
