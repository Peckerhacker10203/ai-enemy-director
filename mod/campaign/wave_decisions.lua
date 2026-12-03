-- Decisions on a wave and on a base's next composition (spec 5.2.9,
-- 5.2.13, 5.5.3, 5.8). Each has a deterministic default; the models are
-- asked within a budget, and their answers only replace that default.
--
-- * Kinds and roles: the wave question and the composition question (mix)
--   go to the operation model (Liquid), the plan and breach questions to the
--   tactic model (Laya). Reply windows: 300 ticks for wave and mix, 120 for
--   plan and breach; after the window the default decides.
-- * Capacity: the questions pending per role never exceed the reply window
--   over the median inference time the host last reported for the role with
--   a reply (map_session), at least 1; before any report, 1. Nor do they
--   exceed the questions the host keeps open per role, which drops the rest
--   unanswered. A reply is a synchronized input, so every peer computes the
--   same cap.
-- * A question is asked only with at least two options; a subject whose
--   question is not asked takes its default.
-- * Waves: every wave of a base that reaches the staging point of a
--   witnessed target (a sector target, or a card its pollution trail
--   found) waits for its one wave question. Waiting waves are asked as
--   places free up, by slots x witnessed value (the purpose rank of the
--   target card; 1 for a trail wave), ties by unique_id. The menu: go at
--   the default target (the default; an outpost is named so), go at one
--   alternative sector, the base's outpost, and hold, offered only while
--   another wave of the base walks to the same staging point before the
--   hold deadline. A wave whose menu offers no choice, or that reaches its
--   staging point at or after its hold deadline, takes the default at
--   once. An asked wave holds while its reply may come, until the window
--   or its hold deadline ends. The default: hold only below the target
--   size or while the plan waits to merge, before the hold deadline. A go
--   answer sends the wave now, also one whose plan waits to merge; at
--   another sector it turns there first (cycle.retarget takes the turn)
--   and goes once it stands at that sector's staging point; a turn that
--   ends at another target (no staging point there, its card gone) leaves
--   the wave to the default. A hold answer
--   holds only while the other wave still walks here and never past the
--   hold deadline. An answer no longer valid (the wave it held for
--   arrived, the sector or outpost left the base's knowledge) gives way to
--   the default. An answer decides only the staging decision it was asked
--   for: once the wave goes (except to walk to its turn), is called away (to
--   a breach, or a clutch to a wave) or its sector left the book, the
--   question closes and the answer and its turn are spent, so a wave that
--   regroups later holds by the default rules (a reserve to its deadline).
-- * Compositions: the base's composition question is asked at most once per
--   cycle (wave_cycle); its menu and default come from composition.options.
-- * A reply after the default, for a wave merged, released or dead, for a
--   composition already bought, or naming an option not offered decides
--   nothing and counts late (map_session).
local orders=require('campaign.wave_orders')
local composition=require('campaign.composition')
local targets=require('campaign.wave_targets')
local session=require('inference.map_session')
local bases=require('field.bases')
local ordered=require('field.ordered')
local decisions={}

local KINDS={'wave','mix','plan','breach'}
local ROLE={wave='operation',mix='operation',plan='tactic',breach='tactic'}
local WINDOW={operation=300,tactic=120}
-- The questions of a map the host keeps open per role (host/Bridge.cs lane
-- limits).
local LANE={operation=16,tactic=32}
local BRIEF={
  wave='A wave of this base stands at its staging point. Choose its target from what its units saw, or hold it for a wave on its way.',
  mix='The next wave of this base gets a clutch. Choose its mix from what the base\'s units saw at this front.',
  plan='A wave of this base is about to attack. Choose its plan from what its units saw.',
  breach='A wave of this base saw a breach in the defense. Choose its move.',
}
-- Waves still on the way to, or holding at, their staging point.
local STAGED={staging=true,holding=true}
-- Waves merge when they hold at staging points within 16 tiles (waves.lua);
-- a wave walking to a point that near walks to the same staging point.
local SAME_STAGING=16

local function state()
  local root=storage.fed_questions
  if not root then
    root={open={},waves={}}
    storage.fed_questions=root
  end
  return root
end

local function pending(root,role,tick)
  local n=0
  for _,q in pairs(root.open) do
    if q.role==role and tick<=q.expires then n=n+1 end
  end
  return n
end

-- min(lane, max(1, floor(window_ms / medianMs))) with window_ms = window x
-- 1000/60.
function decisions.capacity(role)
  local median=session.median(role)
  if not median then return 1 end
  return math.min(LANE[role],math.max(1,math.floor(WINDOW[role]*1000/60/median)))
end

-- Asks the question of the kind about the subject key with the options
-- ({id, label}) unless the role is at its capacity, the subject is asked
-- already, the menu offers no choice or the host cannot take it. Returns
-- the request, or nil when nothing was asked.
function decisions.ask(kind,key,options,default,window,tick)
  local role=ROLE[kind]
  local group=kind..':'..key
  local root=state()
  if root.open[group] or #options<2 or pending(root,role,tick)>=decisions.capacity(role) then return end
  local request=session.request(role,group,storage.fed_generation,tick,window,BRIEF[kind],options)
  if not request then return end
  root.open[group]={role=role,request=request,expires=tick+window,default=default}
  session.tally(kind,'asked')
  return request
end

-- The decision on an asked question: the chosen option and 'answered' once
-- the reply arrived in time; the default and 'default' once the window has
-- passed or the request left the host link (a map rule change, a new host
-- session). Nil while the reply may still come, and for a subject not asked.
function decisions.answer(kind,key,tick)
  local group=kind..':'..key
  local root=state()
  local q=root.open[group]
  if not q then return end
  local choice=session.take(q.role,group,tick)
  if choice then
    root.open[group]=nil
    session.tally(kind,'answered')
    return choice,'answered'
  end
  if tick<=q.expires and session.waiting(q.role,group,q.request) then return end
  root.open[group]=nil
  session.close(q.role,group,q.request)
  session.tally(kind,'defaulted')
  return q.default,'default'
end

-- The subject of an asked question went: its question closes unanswered.
function decisions.close(kind,key)
  local group=kind..':'..key
  local root=state()
  local q=root.open[group]
  if not q then return end
  root.open[group]=nil
  session.close(q.role,group,q.request)
end

-- Per question kind the asked, answered, late and defaulted counts, and per
-- role the reply latency (p50, p95 in milliseconds).
function decisions.status()
  local status={asked={},answered={},late={},defaulted={},latency={}}
  for _,kind in ipairs(KINDS) do
    local row=session.tallies(kind)
    for _,field in ipairs{'asked','answered','late','defaulted'} do status[field][kind]=row[field] end
  end
  for _,role in ipairs{'operation','tactic'} do status.latency[role]=session.latency(role) end
  return status
end

-- The wave holds by default before its hold deadline while it is below its
-- target size or its plan waits to merge.
local function by_default(wave,tick)
  return tick<wave.hold_deadline and (wave.merging or not (wave.target_slots and wave.slots>=wave.target_slots))
end

-- Another wave of the base walks to the wave's staging point.
local function incoming(wave)
  local records=storage.fed_waves and storage.fed_waves.records or {}
  for _,id in ipairs(ordered.keys(records)) do
    local other=records[id]
    if other~=wave and other.base==wave.base and other.phase=='staging' and other.staging
        and (other.staging.x-wave.staging.x)^2+(other.staging.y-wave.staging.y)^2<=SAME_STAGING^2 then
      return true
    end
  end
  return false
end

local function losses(n)
  n=math.floor(n+0.5)
  if n==0 then return 'no recent losses' end
  return n..' recent loss'..(n==1 and '' or 'es')
end

-- "Attack the sector with 3 seen gun turrets, 12 recent losses, 34 slots now".
local function attack(s,wave,noun,sector,tick)
  local picture=composition.picture(s,wave.base,sector,tick)
  return string.format('Attack the %s with %s, %s, %d slots now',noun,
    picture and composition.seen(picture) or 'no seen turrets',losses(picture and picture.deaths or 0),wave.slots)
end

-- The wave's menu and its default option's id. A menu without a choice
-- (the default alone) is asked nothing, so its label is not drawn.
local function wave_options(s,wave,tick)
  local own=wave.target
  local key='wave:'..wave.id..':'
  local base=bases.get(s,wave.base)
  local options={{id=key..'go:'..own.sector}}
  if base then
    local other,outpost
    for _,c in ipairs(targets.candidates(s,wave.base,tick,wave.slots)) do
      if c.sector~=own.sector then
        if targets.outpost(base.book,c.card,tick) then outpost=outpost or c
        else other=other or c end
      end
    end
    if other then options[#options+1]={id=key..'go:'..other.sector,label=attack(s,wave,'sector',other.sector,tick)} end
    if outpost then
      options[#options+1]={id=key..'outpost:'..outpost.card.id,label=attack(s,wave,'outpost',outpost.sector,tick)}
    end
    if incoming(wave) then
      options[#options+1]={id=key..'hold',
        label=string.format('Hold for the wave of this base on its way here: %d s left',math.floor((wave.hold_deadline-tick)/60))}
    end
  end
  if #options>1 then
    options[1].label=attack(s,wave,targets.outpost(base.book,own.card,tick) and 'outpost' or 'sector',own.sector,tick)
  end
  return options,options[1].id
end

local function value(wave)
  if wave.target.kind=='trail' then return wave.slots end
  return wave.slots*(wave.target.card.purpose_rank or 0)
end

-- The wave's question closes, and its answer and turn are spent.
local function spend(id,q)
  if q.asked then decisions.close('wave',id) end
  q.asked,q.queued,q.choice,q.turn,q.turned,q.go=nil,nil,nil,nil,nil,nil
end

-- What the wave's question was asked about ends before the wave went: it is
-- called away, or turns because its sector left the book. A wave not asked
-- yet may still be asked where it stages next.
function decisions.leave(wave)
  local waiting=state().waves
  local q=waiting[wave.id]
  if not q then return end
  if q.queued then waiting[wave.id]=nil else spend(wave.id,q) end
end

-- Closes the questions of waves that left their staging point (merged,
-- released, dead, called away) and asks waiting waves before their hold
-- deadline by rank while the operation role has room, once per tick unless
-- a wave arrived since. A wave asked so is always before its deadline, so
-- its hold option needs only the wave on its way.
local function ask_waiting(s,tick)
  local root=state()
  if root.passed==tick then return end
  root.passed=tick
  local records=storage.fed_waves and storage.fed_waves.records or {}
  local queue={}
  for _,id in ipairs(ordered.keys(root.waves)) do
    local q,wave=root.waves[id],records[id]
    if not (wave and STAGED[wave.phase]) then
      spend(id,q)
      if not wave then root.waves[id]=nil end
    elseif q.queued and tick<wave.hold_deadline then queue[#queue+1]=wave end
  end
  table.sort(queue,function(a,b)
    local x,y=value(a),value(b)
    if x~=y then return x>y end
    return a.id<b.id
  end)
  if not session.ready('operation') then return end
  for _,wave in ipairs(queue) do
    if pending(root,'operation',tick)>=decisions.capacity('operation') then return end
    local options,default=wave_options(s,wave,tick)
    local q=root.waves[wave.id]
    if #options<2 then
      q.queued=nil
      session.tally('wave','defaulted')
    elseif decisions.ask('wave',wave.id,options,default,WINDOW.operation,tick) then
      q.queued,q.asked=nil,true
    end
  end
end

-- The sector or the outpost's card that a choice names.
local function chosen(choice) return choice:match(':go:(.+)$'),choice:match(':outpost:(.+)$') end

-- True when the target is the one the choice names.
local function names(choice,target)
  local sector,card=chosen(choice)
  return sector==target.sector or (card~=nil and target.card~=nil and tostring(target.card.id)==card)
end

-- The answered choice of the wave: true holds, false goes (after the turn
-- it set, when it chose another target), nil when it is no longer valid.
local function follow(s,wave,q,tick)
  local choice=q.choice
  if choice:sub(-5)==':hold' then
    if tick<wave.hold_deadline and incoming(wave) then return true end
    return
  end
  if names(choice,wave.target) then return false end
  local sector,card=chosen(choice)
  local base=bases.get(s,wave.base)
  if not base then return end
  for _,c in ipairs(targets.candidates(s,wave.base,tick,wave.slots)) do
    if (sector and c.sector==sector) or (card and tostring(c.card.id)==card and targets.outpost(base.book,c.card,tick)) then
      q.turn=c
      return false
    end
  end
end

-- The decision on the wave's question at the tick: the answered choice
-- (true holds, false goes), or nil for the default.
local function decide(s,wave,q,tick)
  if q.asked then
    local choice,how=decisions.answer('wave',wave.id,tick)
    if not choice then
      if tick<wave.hold_deadline then return true end
      -- The hold deadline ends the wait for the reply.
      decisions.close('wave',wave.id)
      session.tally('wave','defaulted')
    elseif how=='answered' then q.choice=choice end
    q.asked=nil
  end
  if q.go then return false end
  if q.choice then return follow(s,wave,q,tick) end
end

-- Whether the wave holds at its staging point now (true) or goes (false).
-- The wave layer asks this at every decision on a holding wave.
function decisions.hold(s,wave,tick)
  ask_waiting(s,tick)
  local q=state().waves[wave.id]
  local hold=q and decide(s,wave,q,tick)
  if hold==nil then
    hold=by_default(wave,tick)
    if q and q.queued and not hold then
      q.queued=nil
      session.tally('wave','defaulted')
    end
  end
  -- A wave that goes spends its answer, unless it goes to take its turn.
  if q and not hold and not q.turn then q.choice,q.go=nil,nil end
  return hold
end

-- The target a wave's answer turned it to, once: nil without one.
function decisions.turn(wave)
  local q=state().waves[wave.id]
  local turn=q and q.turn
  if turn then q.turn,q.turned=nil,true end
  return turn
end

-- At its staging point: a wave of a base with a witnessed target waits for
-- its wave question (one at or after its hold deadline is never asked and
-- takes the default at once); then the hold decision, a hold while a turn
-- waits for the wave's next decision, and the default plan (steps nil when
-- no corridor leads to the target). A wave that took its turn goes when this
-- is the target it chose, read before the plan may choose a peripheral one.
-- A paused wave holds whatever it was answered, and no reply is read. An
-- answer read before the pause decides after it; a reply whose 300-tick
-- window ends in the pause is dropped, and the default decides.
function decisions.at_staging(s,wave,tick,paused)
  local root=state()
  local turned=root.waves[wave.id]
  if turned and turned.turned then
    turned.go,turned.turned,turned.choice=names(turned.choice,wave.target) or nil,nil,nil
  end
  local steps=orders.plan_default(s,wave,tick)
  local target=wave.target
  local witnessed=target.kind=='sector' or (target.kind=='trail' and target.card~=nil)
  if steps and wave.base and witnessed and not root.waves[wave.id] then
    root.waves[wave.id]={queued=true}
    root.passed=nil
  end
  local hold=paused or decisions.hold(s,wave,tick)
  local q=root.waves[wave.id]
  return {target=wave.target,hold=hold or (q~=nil and q.turn~=nil),steps=steps}
end

-- The composition of the base's next clutch (5.5.3) and the front it is
-- chosen for. The base's menu is asked when it can be; then the preset is
-- nil until decisions.mix gives it. Otherwise the default: the top-ranked
-- preset at the front of the base's default target, which leads the menu.
function decisions.composition(s,base,tick)
  local options,default,front=composition.options(s,base,tick)
  if decisions.ask('mix',base,options,default,WINDOW.operation,tick) then return nil,front end
  session.tally('mix','defaulted')
  return options[1].preset,front
end

-- The preset of the base's asked composition once decided (the answer, or
-- the default after the window); nil while the reply may still come.
function decisions.mix(base,tick)
  local choice=decisions.answer('mix',base,tick)
  return choice and choice:match('^mix:[^:]+:(.+)$')
end

return decisions
