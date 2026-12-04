-- Decisions on a wave and on a base's next composition (spec 5.2.6, 5.2.9,
-- 5.2.13, 5.2.14, 5.5.3, 5.8). Each has a deterministic default; the models are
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
--   leaves the wave to the default. A hold answer holds only while the other
--   wave still walks here and never past the hold deadline. An answer no
--   longer valid (the wave it held for arrived, the sector or outpost left
--   the base's knowledge) gives way to the default. An answer decides only
--   the staging decision it was asked for: once the wave goes (except to
--   walk to its turn), is called away (to a breach, or a clutch to a wave)
--   or its sector left the book, the question closes and the answer and its
--   turn are spent, so a wave that regroups later holds by the default rules
--   (a reserve to its deadline).
-- * A lone clutch (5.2.11) holds to its hold deadline whatever its size, so a
--   wave of its base can take it along, and is asked its wave question in the
--   last 300 ticks before it.
-- * Commit (5.2.7): while every candidate of the base is a killing ground, a
--   wave holds to its full size or its hold deadline, then goes at its
--   target. Until then its menu would offer no go, so it is not asked and
--   takes the default, which holds it so; an answer that came before is
--   spent. What calls a wave away (a breach, a clutch's wave) still does.
-- * Plans (5.2.14 point 7): each time a wave stands at its staging point
--   with its plan to choose, it is on the default plan of its menu
--   (target_order) and has one plan question, asked once its target is fixed
--   (no wave question of it is open, or can still be asked) while it holds
--   before its hold deadline with at least the base's B slots. Waves wait
--   for a place as for the wave question, by the same rank. The menu shows
--   what the wave knows as it is asked, about the target the wave came for,
--   also when its default strikes a peripheral one; a wave the operation
--   model sent is not offered to wait and merge, and one it sent at the
--   peripheral target itself has no plan to choose. The wave holds while its
--   reply may come, until the window or its hold deadline ends. An answer is
--   taken only while it fits: the option is still offered, and its way meets
--   no turret its label did not count; else the wave stays on its default,
--   re-planned as it was since (waves). A merge asks the merged wave anew. A
--   wave that goes before its question was asked takes the default.
-- * Breaches (5.2.6): the witness of a breach that opens is asked its move
--   at once when it has at least B slots. It goes on with its orders, and
--   the alarm call goes out, while the reply may come; breach.update takes
--   the move. A witness that can take no breach order any more (gone,
--   falling back, called elsewhere) has its question closed.
-- * Compositions: the base's composition question is asked at most once per
--   cycle (wave_cycle); its menu and default come from composition.options.
-- * A reply after the default, for a wave merged, called away, released or
--   dead, for a composition already bought, or naming an option not
--   offered decides nothing and counts late (map_session).
--
-- Shapes: storage.fed_questions = {open={[group]={role, request, expires,
-- default}}, passed=tick, waves={[wave id]=q}}. q holds queued, asked,
-- choice, turn, turned and go for the wave question; aim, the target whose
-- plan is still to choose (nil once chosen), menu ({[option id]={[turret
-- id]=true}} while the question is open, the turrets each option but the
-- default counted) and passed (the tick of the last pass the wave waited in)
-- for the plan question. grounds={tick=, of={[base id]=targets.commit}}, the
-- commits judged at the tick.
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local composition=require('campaign.composition')
local targets=require('campaign.wave_targets')
local session=require('inference.map_session')
local bases=require('field.bases')
local breach=require('field.breach')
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

-- The wave has its target size.
local function full(wave) return wave.target_slots~=nil and wave.slots>=wave.target_slots end

-- The wave holds by default before its hold deadline while it is below its
-- target size or a lone clutch, or its plan waits to merge and a wave to merge
-- with is still on its way.
local function by_default(wave,tick)
  return tick<wave.hold_deadline and (wave.clutch~=nil or (wave.merging and order.coming(wave)) or not full(wave))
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
      if c.sector~=own.sector and not c.lured then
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
    local outpost=own.card and targets.outpost(base.book,own.card,tick)
    options[1].label=attack(s,wave,outpost and 'outpost' or 'sector',own.sector,tick)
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

-- The wave has no plan to choose: an open plan question closes.
local function end_plan(q,id)
  if q.menu then decisions.close('plan',id) end
  q.aim,q.menu,q.passed=nil,nil,nil
end

-- The wave's questions close, and its answer and turn are spent.
local function spend(q,id)
  if q.asked then decisions.close('wave',id) end
  end_plan(q,id)
  q.asked,q.queued,q.choice,q.turn,q.turned,q.go=nil,nil,nil,nil,nil,nil
end

-- What the wave's questions were asked about ends before the wave went: it
-- is called away, or turns because its sector left the book. A wave whose
-- wave question was not asked yet may still be asked where it stages next.
function decisions.leave(wave)
  local waiting=state().waves
  local q=waiting[wave.id]
  if not q then return end
  local queued=q.queued
  spend(q,wave.id)
  if queued then waiting[wave.id]=nil end
end

-- A waiting wave can be asked: before its hold deadline, not while it rests
-- as a lone clutch in the budget's pause (resting), and not once the engine
-- took its group apart: its record stays until the next check, and what a
-- menu reads is gone.
local function askable(wave,tick,resting)
  return wave.group.valid and tick<wave.hold_deadline and not (resting and wave.clutch)
end

-- A lone clutch waits for the next wave of its base, so its wave question comes
-- only when its hold ends within the reply window (ruling N-6): every answer but
-- a hold sends it.
local function early(wave,tick)
  return wave.clutch~=nil and tick<wave.hold_deadline-WINDOW.operation
end

-- Closes the questions of waves that left their staging point (merged,
-- released, dead) and asks waiting waves before their hold deadline by rank
-- while the operation role has room, once per tick unless a wave arrived
-- since. A wave asked so is always before its deadline, so its hold option
-- needs only the wave on its way.
local function ask_waiting(s,tick,resting)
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
      if wave.phase~='holding' then end_plan(q,id) end
      if q.queued and askable(wave,tick,resting) and not early(wave,tick) then queue[#queue+1]={wave=wave,value=value(wave,wave.target)} end
    end
  end
  if not session.ready('operation') then return end
  for _,row in ipairs(rank(queue)) do
    if pending(root,'operation',tick)>=decisions.capacity('operation') then return end
    local wave=row.wave
    local q=root.waves[wave.id]
    local options,default={}
    if not committed(s,wave,tick) then options,default=wave_options(s,wave,tick) end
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
    if not c.lured and (sector and c.sector==sector
        or card and tostring(c.card.id)==card and targets.outpost(base.book,c.card,tick)) then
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

-- The wave's target is fixed: its wave question is decided, or cannot be
-- asked.
local function fixed(q)
  return not q.asked and not (q.queued and session.ready('operation'))
end

-- The operation model sent the wave at the target.
local function sent_at(q,target)
  return q.go==true or (q.choice~=nil and names(q.choice,target))
end

-- The plan menu of the target the wave came for, as it knows the turrets
-- now, and its default; empty when no corridor leads there any more.
local function plan_menu(s,wave,q,tick)
  local target=wave.target
  wave.target=q.aim
  order.renew(s,wave)
  local options,default=order.options(s,wave,tick,sent_at(q,q.aim))
  wave.target=target
  return options,default
end

-- The wave holds on the option of its plan menu.
local function take(wave,q,option)
  wave.target=q.aim
  orders.hold(wave,orders.take(wave,option))
end

-- Asks the wave's plan question. The wave takes the default plan of the
-- menu it is asked. Without a corridor, a choice or a host that takes the
-- question, the wave's default decides.
local function ask_plan(s,wave,q,tick)
  local options,default=plan_menu(s,wave,q,tick)
  local menu={}
  for _,o in ipairs(options) do
    if o.id==default then take(wave,q,o)
    else
      menu[o.id]={}
      for _,t in ipairs(o.corridor and o.corridor.set or {}) do menu[o.id][t.id]=true end
    end
  end
  if decisions.ask('plan',wave.id,options,default,WINDOW.tactic,tick) then
    q.menu=menu
  else
    end_plan(q,wave.id)
    session.tally('plan','defaulted')
  end
end

-- The wave waits for its plan question: it holds with its plan to choose, its
-- target fixed and no turn to another one to take, with at least the given
-- slots.
local function due(q,wave,tick,least,resting)
  return q.aim~=nil and not q.menu and not q.turn and wave.phase=='holding' and fixed(q) and wave.slots>=least
    and askable(wave,tick,resting)
end

-- Asks the waves whose plan question is due by rank while the tactic role
-- has room, and marks them as passed at the tick.
local function ask_plans(s,tick,least,resting)
  local root=state()
  local records=storage.fed_waves.records
  local queue={}
  for _,id in ipairs(ordered.keys(root.waves)) do
    local q,wave=root.waves[id],records[id]
    if wave and due(q,wave,tick,least,resting) then
      q.passed=tick
      queue[#queue+1]={wave=wave,value=value(wave,q.aim)}
    end
  end
  for _,row in ipairs(rank(queue)) do
    if pending(root,'tactic',tick)>=decisions.capacity('tactic') then return end
    ask_plan(s,row.wave,root.waves[row.wave.id],tick)
  end
end

-- The wave takes the plan decided on while it fits: still offered, and with
-- no turret on its way that the menu did not count. The default needs no
-- taking: the wave is on it.
local function take_plan(s,wave,q,choice,tick)
  local known=q.menu[choice]
  if not known then return end
  for _,o in ipairs(plan_menu(s,wave,q,tick)) do
    local fits=o.id==choice
    for _,t in ipairs(o.corridor and o.corridor.set or {}) do fits=fits and known[t.id]==true end
    if fits then return take(wave,q,o) end
  end
end

-- True while the wave waits for the reply to its plan question, which is
-- asked here once it can be. One pass per tick asks all waves due then; only
-- a wave that became due since starts another.
local function plan_open(s,wave,q,tick,least,resting)
  if not q.menu then
    if sent_at(q,wave.target) and not sent_at(q,q.aim) then
      end_plan(q,wave.id)
      session.tally('plan','defaulted')
      return false
    end
    if q.passed~=tick and session.ready('tactic') and due(q,wave,tick,least,resting) then ask_plans(s,tick,least,resting) end
    return q.menu~=nil
  end
  local choice=decisions.answer('plan',wave.id,tick)
  if choice then take_plan(s,wave,q,choice,tick)
  elseif tick<wave.hold_deadline then return true
  -- The hold deadline ends the wait for the reply.
  else session.tally('plan','defaulted') end
  end_plan(q,wave.id)
  return false
end

-- Whether the wave holds at its staging point now (true) or goes (false).
-- The wave layer asks this at every decision on a holding wave; least is
-- the base's B slots (5.2.4), resting true while the budget's pause keeps
-- lone clutches back.
function decisions.hold(s,wave,tick,least,resting)
  ask_waiting(s,tick,resting)
  local q=state().waves[wave.id]
  local hold=q and decide(s,wave,q,tick)
  local default=hold==nil
  if default then
    hold=by_default(wave,tick)
    if q and q.queued and not hold then
      q.queued=nil
      session.tally('wave','defaulted')
    end
  end
  if q and q.aim and not q.turn then
    if plan_open(s,wave,q,tick,least,resting) then return true end
    -- The plan the wave is on now may wait to merge.
    if default then hold=by_default(wave,tick) end
    if q.aim and not hold then
      end_plan(q,wave.id)
      session.tally('plan','defaulted')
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
-- takes the default at once) and has its plan to choose; until then it
-- holds on the default plan. An older plan question (from before a merge)
-- closes. Then the hold decision, with a hold while a turn waits for the
-- wave's next decision, and staged: false when no corridor leads to the
-- target. A wave that took its turn goes when this is the target it chose,
-- read before the plan may choose a peripheral one. A lone clutch that rests
-- in the budget's pause holds whatever it was answered, is asked nothing, and
-- no reply is read. After the pause an answer read before it decides, and so
-- does a reply that arrived within its window, unless the pause ended more
-- than 600 ticks past that window (map_session): then the default decides.
-- least and resting as for decisions.hold.
function decisions.at_staging(s,wave,tick,least,resting)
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
    end_plan(q,wave.id)
    q.aim,root.passed=aim,nil
  end
  local hold=(resting and wave.clutch~=nil) or decisions.hold(s,wave,tick,least,resting)
  local q=root.waves[wave.id]
  return {staged=true,hold=hold or (q~=nil and q.turn~=nil)}
end

-- A breach opened (5.2.6): its witness is asked its move when it can take
-- one and has at least the given slots, the base's B.
function decisions.breach_opened(entry,tick,least)
  local wave=storage.fed_waves.records[entry.wave]
  if not breach.callable(wave,tick) or wave.slots<least then return end
  local options={}
  for i,id in ipairs(breach.moves(wave,entry)) do options[i]={id=id,label=breach.label(wave,entry,id)} end
  if decisions.ask('breach',wave.id,options,'breach:'..breach.default(wave,entry),WINDOW.tactic,tick) then
    entry.question='open'
  end
end

-- The decision on the witness's move at the entry, for breach.update: the
-- chosen move, or nil for the default; the second value is true while the
-- reply may still come.
function decisions.breach_move(wave,entry,tick)
  if entry.question~='open' then
    session.tally('breach','defaulted')
    return
  end
  if not (wave and breach.callable(wave,tick)) then
    decisions.close('breach',entry.wave)
    return
  end
  local choice,how=decisions.answer('breach',entry.wave,tick)
  if not choice then return nil,true end
  return how=='answered' and choice or nil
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
