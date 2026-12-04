-- Decisions on a wave and on a base's next composition (spec 5.2.9,
-- 5.2.13, 5.2.14, 5.5.3, 5.8). Each has a deterministic default; the models are
-- asked within a budget, and their answers only replace that default.
--
-- * Kinds: the wave question and the composition question (mix), both to the
--   operation model, with a reply window of 300 ticks; after it the default
--   decides.
-- * Capacity: the questions pending never exceed the reply window over the
--   median inference time the host last reported with a reply (map_session),
--   at least 1; before any report, 1. Nor do they exceed the questions the
--   host keeps open, which drops the rest unanswered. A reply is a
--   synchronized input, so every peer computes the same cap.
-- * A question is asked only with at least two options; a subject whose
--   question is not asked takes its default.
-- * Words (5.9.3): the host asks each kind its own question with its rule of
--   thumb. A label names what that rule compares in words (number_words), beside
--   or before the numbers: a label cut to fit the datagram keeps its words.
-- * Waves: every wave of a base that reaches the staging point of a
--   witnessed target (a sector target, or what its pollution trail found, a
--   card or a turret) waits for its one wave question. Waiting waves are asked as
--   places free up, by slots x witnessed value (the purpose rank of the
--   target card; 1 for a trail wave), ties by unique_id. The menu: go at
--   the default target (the default; an outpost is named so), go at one
--   alternative sector, the base's outpost, and hold, offered only while
--   another wave of the base walks to the same staging point before the
--   hold deadline. A wave whose menu offers no choice, or that reaches its
--   staging point at or after its hold deadline, takes the default at
--   once. An asked wave holds while its reply may come, until the window or
--   its hold deadline ends. The default: hold only below the target size or
--   while the plan waits to merge with a wave still on its way, before the
--   hold deadline. A go answer sends the wave now, also one whose plan waits
--   to merge; at another sector it turns there first (cycle.retarget takes
--   the turn) and goes once it stands at that sector's staging point; a turn
--   that ends at another target (no staging point there, its card gone)
--   leaves the wave to the default. Its word is binding (ruling T37-6): a wave
--   it sent at the target it came for leaves a wait to merge or a peripheral
--   strike for the default plan there. A wave whose card goes as it is sent
--   keeps its answer when it turns to another card of that sector. A hold
--   answer holds only while the other wave still walks here and never past
--   the hold deadline. An answer no longer valid (the wave it held for
--   arrived, the sector or outpost left the base's knowledge) gives way to
--   the default. An answer decides only the staging decision it was asked
--   for: once the wave goes (except to walk to its turn), is called away (to
--   a breach) or its sector left the book, the question closes and the answer
--   and its turn are spent, so a wave that regroups later holds by the
--   default rules (a reserve to its deadline).
-- * Commit (5.2.7): while every candidate of the base is a killing ground, a
--   wave holds to its full size or its hold deadline, then goes at its
--   target. Until then its menu would offer no go, so it is not asked and
--   takes the default, which holds it so; an answer that came before is
--   spent. A breach that calls a wave away still does.
-- * Plans (5.2.14 point 7): each time a wave stands at its staging point it
--   takes the default plan of target_order. No model is asked: code picks the
--   best way as well.
-- * Compositions: the base's composition question is asked at most once per
--   cycle (wave_cycle); its menu and default come from composition.options.
-- * A reply after the default, for a wave merged, called away, released or
--   dead, for a composition already bought, or naming an option not
--   offered decides nothing and counts late (map_session).
--
-- Shapes: storage.fed_questions = {open={[group]={request, expires, default}},
-- passed=tick, waves={[wave id]=q}}. q holds queued, asked, choice, turn,
-- turned, go, went (the tick an answer sent it) and aim, the target the wave
-- came for while it holds at its staging point, which a peripheral strike
-- leaves. grounds={tick=, of={[base id]=targets.commit}}, the commits judged
-- at the tick.
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local composition=require('campaign.composition')
local targets=require('campaign.wave_targets')
local session=require('inference.map_session')
local words=require('inference.number_words')
local bases=require('field.bases')
local traps=require('field.traps')
local ordered=require('field.ordered')
local decisions={}

local KINDS={'wave','mix'}
local ROLE='operation'
local WINDOW=300
-- The questions of a map the host keeps open for the role (host/Bridge.cs
-- lane limits).
local LANE=16
local BRIEF={
  wave='A wave of this base stands at its staging point. Choose its target from what its units saw, or hold it for a wave on its way.',
  mix='The next wave of this base gets a clutch. Choose its mix from what the base\'s units saw at this front.',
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

local function pending(root,tick)
  local n=0
  for _,q in pairs(root.open) do
    if tick<=q.expires then n=n+1 end
  end
  return n
end

-- min(lane, max(1, floor(window_ms / medianMs))) with window_ms = window x
-- 1000/60.
function decisions.capacity()
  local median=session.median(ROLE)
  if not median then return 1 end
  return math.min(LANE,math.max(1,math.floor(WINDOW*1000/60/median)))
end

-- Asks the question of the kind about the subject key with the options
-- ({id, label}) unless the capacity is taken, the subject is asked already,
-- the menu offers no choice or the host cannot take it. Returns the request,
-- or nil when nothing was asked.
function decisions.ask(kind,key,options,default,tick)
  local group=kind..':'..key
  local root=state()
  if root.open[group] or #options<2 or pending(root,tick)>=decisions.capacity() then return end
  local request=session.request(ROLE,group,storage.fed_generation,tick,WINDOW,BRIEF[kind],options)
  if not request then return end
  root.open[group]={request=request,expires=tick+WINDOW,default=default}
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
  local choice=session.take(ROLE,group,tick)
  if choice then
    root.open[group]=nil
    session.tally(kind,'answered')
    return choice,'answered'
  end
  if tick<=q.expires and session.waiting(ROLE,group,q.request) then return end
  root.open[group]=nil
  session.close(ROLE,group,q.request)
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
  session.close(ROLE,group,q.request)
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

-- The wave has its target size.
local function full(wave) return wave.target_slots~=nil and wave.slots>=wave.target_slots end

-- The wave holds by default before its hold deadline while it is below its
-- target size, or its plan waits to merge and a wave to merge with is still on
-- its way.
local function by_default(wave,tick)
  return tick<wave.hold_deadline and ((wave.merging and order.coming(wave)) or not full(wave))
end

-- The commit of its base keeps the wave at its staging point. A base is judged
-- once per tick, and only for a wave its size and deadline would let wait.
local function committed(s,wave,tick)
  if tick>=wave.hold_deadline or full(wave) then return false end
  local root=state()
  if not root.grounds or root.grounds.tick~=tick then root.grounds={tick=tick,of={}} end
  local of=root.grounds.of
  if of[wave.base]==nil then of[wave.base]=targets.commit(s,wave.base,tick) end
  return targets.bound(of[wave.base],wave.slots)
end

-- Another wave of the base walks to the wave's staging point.
local function incoming(wave)
  local records=storage.fed_waves and storage.fed_waves.records or {}
  for _,id in ipairs(ordered.keys(records)) do
    local other=records[id]
    if other~=wave and other.group.valid and other.base==wave.base and other.phase=='staging' and other.staging
        and (other.staging.x-wave.staging.x)^2+(other.staging.y-wave.staging.y)^2<=SAME_STAGING^2 then
      return true
    end
  end
  return false
end

local function losses(n)
  if n==0 then return 'no recent losses' end
  return n..' recent loss'..(n==1 and '' or 'es')
end

-- What the base knows of the way to the target: a trap, else a hole that a corridor may
-- lead through.
local function way(base,wave,target,seen,tick)
  if traps.exposure(base.book,{base.anchor,target.goal})>0 then return ', a known trap on the way' end
  return order.weak_points(base,wave,target,seen,tick)[1] and ', an open hole on the way' or ''
end

-- "Attack the sector (turrets: some; losses: some; large wave): 3 seen gun turrets, 12
-- recent losses, 34 slots now", for a target of the base and the turrets the wave counts as
-- standing. With turrets of every class it stays below the 240 characters the host reads.
local function attack(s,wave,base,noun,target,seen,tick)
  local picture=composition.approach(s,base,target,seen,tick)
  local lost=math.floor(picture.deaths+0.5)
  return string.format('Attack the %s (turrets: %s; losses: %s; %s): %s, %s%s, %d slots now',noun,
    words.turrets(picture.exposure),words.losses(lost),words.slots(wave.slots),composition.seen(picture),losses(lost),
    way(base,wave,target,seen,tick),wave.slots)
end

-- The wave's menu and its default option's id. A menu without a choice
-- (the default alone) is asked nothing, so its label is not drawn.
local function wave_options(s,wave,tick)
  local own=wave.target
  local key='wave:'..wave.id..':'
  local base=bases.get(s,wave.base)
  local options={{id=key..'go:'..own.sector}}
  if base then
    local seen=order.seen(s,wave)
    local other,outpost
    for _,c in ipairs(targets.candidates(s,wave.base,tick,wave.slots)) do
      if c.sector~=own.sector and not c.last then
        if targets.outpost(base.book,c.card,tick,seen) then outpost=outpost or c
        else other=other or c end
      end
    end
    if other then options[#options+1]={id=key..'go:'..other.sector,label=attack(s,wave,base,'sector',other,seen,tick)} end
    if outpost then
      options[#options+1]={id=key..'outpost:'..outpost.card.id,label=attack(s,wave,base,'outpost',outpost,seen,tick)}
    end
    if incoming(wave) then
      local left=math.floor((wave.hold_deadline-tick)/60)
      options[#options+1]={id=key..'hold',
        label=string.format('Hold for the wave of this base on its way here: %d s left (%s)',left,words.seconds(left))}
    end
    if #options>1 then
      local open=own.card and targets.outpost(base.book,own.card,tick,seen)
      options[1].label=attack(s,wave,base,open and 'outpost' or 'sector',own,seen,tick)
    end
  end
  return options,options[1].id
end

local function value(wave,target)
  if target.kind=='trail' then return wave.slots end
  return wave.slots*(target.card.purpose_rank or 0)
end

-- The waiting waves ({wave, value}) in the order they are asked: by value,
-- ties by unique_id.
local function rank(queue)
  table.sort(queue,function(a,b)
    if a.value~=b.value then return a.value>b.value end
    return a.wave.id<b.wave.id
  end)
  return queue
end

-- The wave's question closes, and its answer and turn are spent.
local function spend(q,id)
  if q.asked then decisions.close('wave',id) end
  q.asked,q.queued,q.choice,q.turn,q.turned,q.go,q.aim=nil,nil,nil,nil,nil,nil,nil
end

-- What the wave's question was asked about ends before the wave went: it
-- is called away, or turns because its sector left the book. A wave that was
-- not asked yet may still be asked where it stages next.
function decisions.leave(wave)
  local waiting=state().waves
  local q=waiting[wave.id]
  if not q then return end
  local queued=q.queued
  spend(q,wave.id)
  if queued then waiting[wave.id]=nil end
end

-- A waiting wave can be asked: before its hold deadline, and not once the engine
-- took its group apart: its record stays until the next check, and what a
-- menu reads is gone.
local function askable(wave,tick) return wave.group.valid and tick<wave.hold_deadline end

-- Closes the questions of waves that left their staging point (merged,
-- released, dead) and asks waiting waves before their hold deadline by rank
-- while the operation role has room, once per tick unless a wave arrived
-- since. A wave asked so is always before its deadline, so its hold option
-- needs only the wave on its way.
local function ask_waiting(s,tick)
  local root=state()
  if root.passed==tick then return end
  root.passed=tick
  local records=storage.fed_waves and storage.fed_waves.records or {}
  local queue={}
  for _,id in ipairs(ordered.keys(root.waves)) do
    local q,wave=root.waves[id],records[id]
    if not (wave and STAGED[wave.phase]) then
      spend(q,id)
      if not wave then root.waves[id]=nil end
    else
      if wave.phase~='holding' then q.aim=nil end
      if q.queued and askable(wave,tick) then queue[#queue+1]={wave=wave,value=value(wave,wave.target)} end
    end
  end
  if not session.ready(ROLE) then return end
  for _,row in ipairs(rank(queue)) do
    if pending(root,tick)>=decisions.capacity() then return end
    local wave=row.wave
    local q=root.waves[wave.id]
    local options,default={}
    if not committed(s,wave,tick) then options,default=wave_options(s,wave,tick) end
    if #options<2 then
      q.queued=nil
      session.tally('wave','defaulted')
    elseif decisions.ask('wave',wave.id,options,default,tick) then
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
-- it set, when it chose another target), nil when it is no longer valid. A
-- turn set before and not taken yet is judged anew.
local function follow(s,wave,q,tick)
  q.turn=nil
  local choice=q.choice
  if choice:sub(-5)==':hold' then
    if tick<wave.hold_deadline and incoming(wave) then return true end
    return
  end
  if names(choice,wave.target) or (q.aim and names(choice,q.aim)) then return false end
  local sector,card=chosen(choice)
  local base=bases.get(s,wave.base)
  if not base then return end
  for _,c in ipairs(targets.candidates(s,wave.base,tick,wave.slots)) do
    if not c.last and (sector and c.sector==sector
        or card and tostring(c.card.id)==card and targets.outpost(base.book,c.card,tick,order.seen(s,wave))) then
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
  if (q.go or q.choice and q.choice:sub(-5)~=':hold') and committed(s,wave,tick) then q.go,q.choice,q.turn=nil,nil,nil end
  if q.go then return false end
  if q.choice then return follow(s,wave,q,tick) end
end

-- The operation model sent the wave at the target.
local function sent_at(q,target)
  return q.go==true or (q.choice~=nil and names(q.choice,target))
end

-- The operation model chose the wave's target: it sent the wave there at this tick, or
-- turned it there.
function decisions.chose(wave,tick)
  local q=state().waves[wave.id]
  return q~=nil and (q.turned==true or q.went==tick)
end

-- A wave the operation model sent at the target it came for leaves a peripheral
-- strike or a wait to merge for the plan of a wave that goes there, with the
-- turrets it knows now. Without a corridor it keeps what it has.
local function bind(s,wave,q,tick)
  local aim=wave.merging and wave.target or wave.plan=='peripheral' and q.aim
  if not (aim and sent_at(q,aim)) then return end
  local held=wave.target
  wave.target=aim
  order.renew(s,wave)
  local steps=orders.plan_default(s,wave,tick,true,true)
  if steps then orders.hold(wave,steps) else wave.target=held end
end

-- Whether the wave holds at its staging point now (true) or goes (false).
-- The wave layer asks this at every decision on a holding wave.
function decisions.hold(s,wave,tick)
  ask_waiting(s,tick)
  local q=state().waves[wave.id]
  local hold=q and decide(s,wave,q,tick)
  if hold==false then bind(s,wave,q,tick) end
  if hold==nil then
    hold=by_default(wave,tick)
    if q and q.queued and not hold then
      q.queued=nil
      session.tally('wave','defaulted')
    end
  end
  -- A wave that goes spends its answer, unless it goes to take its turn.
  if q and not hold and not q.turn then
    q.went=sent_at(q,wave.target) and tick or nil
    q.choice,q.go,q.aim=nil,nil,nil
  end
  return hold
end

-- The wave turned to another card of its target's sector as it went: an answer that
-- sent it there at this tick holds for that card too.
function decisions.again(wave,tick)
  local q=state().waves[wave.id]
  if q and q.went==tick then q.turned,q.choice=true,'wave:'..wave.id..':go:'..wave.target.sector end
end

-- The target a wave's answer turned it to, once: nil without one.
function decisions.turn(wave)
  local q=state().waves[wave.id]
  local turn=q and q.turn
  if turn then q.turn,q.turned=nil,true end
  return turn
end

-- At its staging point the wave holds on its default plan (target_order). One of a
-- base with a witnessed target waits for its wave question; one at or after its hold
-- deadline is never asked and takes the default at once. Then the hold decision, with a
-- hold while a turn waits for the wave's next decision, and staged: false when no
-- corridor leads to the target. A wave that took its turn goes when this is the target
-- it chose, read before the plan may choose a peripheral one.
function decisions.at_staging(s,wave,tick)
  local root=state()
  local turned=root.waves[wave.id]
  if turned and turned.turned then
    turned.go,turned.turned,turned.choice=names(turned.choice,wave.target) or nil,nil,nil
  end
  local aim=wave.target
  local steps=orders.plan_default(s,wave,tick)
  if not steps then return {staged=false} end
  orders.hold(wave,steps)
  local witnessed=aim.kind=='sector' or (aim.kind=='trail' and aim.goal~=nil)
  if wave.base and witnessed then
    local q=root.waves[wave.id] or {queued=true}
    root.waves[wave.id]=q
    q.aim,root.passed=aim,nil
  end
  local hold=decisions.hold(s,wave,tick)
  local q=root.waves[wave.id]
  return {staged=true,hold=hold or (q~=nil and q.turn~=nil)}
end

-- The composition of the base's next clutch (5.5.3) and the front it is
-- chosen for. The base's menu is asked when it can be; then the preset is
-- nil until decisions.mix gives it. Otherwise the default: the top-ranked
-- preset at the front of the base's default target, which leads the menu.
function decisions.composition(s,base,tick)
  local options,default,front=composition.options(s,base,tick)
  if decisions.ask('mix',base,options,default,tick) then return nil,front end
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
