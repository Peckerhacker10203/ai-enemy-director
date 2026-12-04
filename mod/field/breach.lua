-- Breach exploitation (spec 5.2.6): a hole a wave knocks into a defense line
-- pulls in more waves, which widen it and push through.
--
-- * Recognition. A breach is recorded when a player turret, wall or gate
--   dies and either the killer is a tracked member of a commanded wave or a
--   living tracked member stands within its own sight of the dead entity.
--   Only what a living member saw counts. The witness wave files the breach
--   in its notes (delivered as 5.7.1) and marks the dead turret destroyed.
--   A wall or gate is filed only where the notes hold no breach within 24
--   tiles yet: one wave files at most one wall breach per 24 tiles between
--   deliveries. The notes and the book hold the same number of breaches at
--   most (intelligence.merge_breaches). While the Director commands no wave,
--   nothing is looked for.
-- * The call. A base calls at most once per 600 ticks (a wave without a
--   base counts as its own), into a queue of at most 16 entries; one entry is
--   processed per 60 ticks. It reaches commanded waves within the call radius
--   (96 / 128 / 160 / 192 tiles by difficulty) that are on their way to or at
--   a staging point or out at a target, at most 4 per entry, nearest first,
--   each wave at most once per 1,800 ticks. A Director clutch on its way
--   to its base's wave and regrouped reserves are not called; the clutch goes
--   with its wave when that one is (waves). A wave in focus fire (5.2.14) is
--   not called either: it has a step ahead that attacks a turret still
--   standing. A called wave learns
--   only the breach point and the seen turrets the witness held within 24
--   tiles of it.
-- * Widen and push. One called wave per neighbouring seen turret attacks
--   the area at that turret (radius 12, by_damage); a wave beyond the
--   assigned turrets attacks the area at the breach (radius 12, by_damage)
--   and waits there. A wave widens in its own order: first the turret
--   whose walk from where the wave stands lies least inside the reach of
--   the other turrets it sees standing (walk_exposure), then the one
--   nearest the breach, then the lower id. After each order a wave attacks
--   the next turret in that order it still sees standing within 24 tiles
--   and has not attacked yet; when it attacked every one still standing it
--   holds in renewed stops of 600 ticks while the breach is younger than
--   3,600 ticks, then walks home. Only once no turret the wave sees stands
--   within 24 tiles of the breach does it push: attack_area at its own goal
--   (a called wave only if that lies behind the line), else at the nearest
--   card of its notes behind it, else 32 tiles inward along its approach. The
--   approach runs from where the wave came from (a called wave: where the call
--   found it; the witness: its staging point, else where it gathered) through
--   the breach. A wave attacks each turret once, so its widening ends. After
--   the push it goes on with the targets around it like any wave
--   (wave_orders.further).
-- * Inside (ruling T37-11, breach.passed). A wave that crossed the line at a hole and
--   stands behind it is inside: wave.inside={position=the hole, tick, slots=what it had
--   then, beside=true when it came in through none of the holes known,
--   razed=true once it destroyed a building there, known=true once its base knows that,
--   told=true once it knows what became of the wave (wave_notes)}. It takes no more
--   calls and no move at a breach.
-- * The way (ruling T37-12). wave.way={position, slots} is the hole its base last sent
--   the wave through and with what: the one its plan leads through (breach.led), or the
--   breach it was called to. A wave that does not come back leaves its base that alone.
--   A seen turret leaves a gap uncovered only from about where a wave stages for it, so a
--   staging point often lies behind the gap: the walk there counts like a plan until the
--   wave has arrived. One that holds was sent through none.
-- * The witness takes its move, one of breach:widen-left,
--   breach:widen-right, breach:push or breach:hold (a hold renews its finite
--   stops while the breach is younger than 3,600 ticks). The field model is
--   asked for it as the breach opens (wave_decisions); the called waves do
--   not wait for the reply, and the witness takes its move once it is
--   decided. A witness not dispatched yet is not offered to hold: it holds
--   at its staging point by its own hold deadline, and a breach order would
--   dispatch it. A witness in focus fire takes no move: the fall of a turret
--   of its set, or of a wall on the way to it, is part of its plan (ruling
--   T37-1). An unknown move, and a side with no standing turret left
--   that no other wave took, take the default. Default: push with at least
--   half its dispatch slots, else widen toward the side with fewer seen
--   turrets, among the sides that have any (ties to the left); with no seen
--   turret on either side it pushes.
-- * Open. A queue entry is open for 3,600 ticks while fewer than 4 waves
--   went to it. A breach the base book holds (delivered by survivors) counts
--   as a weak point for 36,000 ticks (ruling T37-13), from the last time a wave came
--   in through it alive, or until a unit sees a wall or gate in it again
--   (intelligence.note_closed). Either closes once a turret is seen
--   standing at the breach spot (within 3 tiles: a turret rebuilt there)
--   after the breach, as the deciding base's book shows it. A turret the
--   witness saw standing at the spot when the breach opened (beside the
--   dead wall) does not close it.
-- * A trap of the base (ruling T37-12) is no weak point, and no wave is called there.
-- * The call radius comes from the wave rules' difficulty, for the call
--   and for the default order alike.
--
-- Shapes: entry = {id, position, tick, type, dead=unit number of what fell,
-- wave=witness id, base,
-- turrets={sighting}, near={[turret id]=true}, waves=n sent,
-- assigned={[turret id]=true}, called=tick, question="open"|"decided" when
-- the witness was asked}; a filed breach is {position,
-- tick, type, near}; wave.breach = {entry=id, point, from, tick, type, near,
-- done={[turret id]=true}, pushed, holding, own=true for the witness};
-- wave.breach_sector is the sector of the breach it was called to, none once it
-- pushes at its own goal (wave_notes); an order is
-- {kind="widen"|"wait"|"push"|"hold", position}.
local notes=require('campaign.wave_notes')
local exposure=require('field.walk_exposure')
local crossing=require('field.line_crossing')
local units=require('campaign.brood_units')
local roster=require('campaign.wave_roster')
local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local seen_turret=require('field.seen_turret')
local bases=require('field.bases')
local traps=require('field.traps')
local ordered=require('field.ordered')
local breach={queue_limit=16,process_ticks=60,base_cooldown=600,wave_cooldown=1800,waves_per_entry=4,
  widen_radius=12,near=24,inward=32,open_ticks=3600,spot=3}

local QUEUE,PROCESS,BASE_COOLDOWN,WAVE_COOLDOWN=breach.queue_limit,breach.process_ticks,breach.base_cooldown,breach.wave_cooldown
local PER_ENTRY,NEAR,INWARD,OPEN,SPOT=breach.waves_per_entry,breach.near,breach.inward,breach.open_ticks,breach.spot
-- The longest sight of a wave member: units.sight caps every unit but a
-- scout at 36 tiles, and scouts never join a wave.
local SIGHT=36
-- The holes a wave is looked at for having come in through (breach.passed), and how far
-- from its track they lie at most.
local LOOKS,OFF=3,crossing.off
local TURRETS={'turret','ammo-turret','electric-turret','fluid-turret'}
local WALLS={wall=true,gate=true}
local MOVES={['breach:widen-left']='left',['breach:widen-right']='right',['breach:push']='push',['breach:hold']='hold'}
local CALLED={staging=true,holding=true,dispatched=true,breach=true}

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

function breach.state()
  local st=storage.fed_breaches
  if not st then
    st={queue={},called={},next_id=0}
    storage.fed_breaches=st
  end
  return st
end

-- The queue entry with the id, or nil.
function breach.entry(id)
  local st=storage.fed_breaches
  for _,entry in ipairs(st and st.queue or {}) do
    if entry.id==id then return entry end
  end
end

-- The commanded wave that tracks the unit, or nil.
local function wave_of(unit)
  local commandable=unit.valid and unit.type=='unit' and unit.commandable
  local group=commandable and commandable.parent_group
  local wave=group and group.valid and roster.wave(group.unique_id)
  return wave and wave.members[unit.unit_number] and wave or nil
end

-- The witness wave and its member: the killer, else the tracked member
-- nearest the dead entity (ties to the lower unit number) that sees it.
local function witness(event)
  local cause=event.cause
  local wave=cause and wave_of(cause)
  if wave then return wave,cause end
  local e=event.entity
  local best,nearest
  for _,unit in ipairs(e.surface.find_entities_filtered{position=e.position,radius=SIGHT,type='unit',force=game.forces.enemy}) do
    local d=dist2(unit.position,e.position)
    local owner=d<=units.sight(unit)^2 and wave_of(unit)
    if owner and (not best or d<nearest or (d==nearest and unit.unit_number<best.unit_number)) then
      best,nearest,wave=unit,d,owner
    end
  end
  return wave,best
end

-- The turrets the member sees standing at the spot of the dead entity, by
-- unit number (only a player turret can ever match a book sighting).
local function standing_at(e,unit)
  local near={}
  local sight=units.sight(unit)
  for _,x in ipairs(e.surface.find_entities_filtered{position=e.position,radius=SPOT,type=TURRETS}) do
    if x~=e and x.valid and dist2(x.position,unit.position)<=sight^2 then near[x.unit_number]=true end
  end
  return near
end

-- A wall or gate already filed within 24 tiles is the same breach.
local function filed(own,p)
  for _,b in ipairs(own.breaches) do
    if dist2(b.position,p)<=NEAR^2 then return true end
  end
  return false
end

local function copy(d) return {id=d.id,name=d.name,type=d.type,position=point(d.position),reach=d.reach,quality=d.quality,seen=d.seen} end

-- Nearest the point first, ties to the lower id.
local function by_distance(list,p)
  table.sort(list,function(a,b)
    local da,db=dist2(a.position,p),dist2(b.position,p)
    if da~=db then return da<db end
    return a.id<b.id
  end)
  return list
end

-- The witness's seen turrets within 24 tiles of the breach, as copies.
local function seen_near(wave,p)
  local list={}
  for _,d in ipairs(notes.of(wave).defenses) do
    if not d.destroyed and dist2(d.position,p)<=NEAR^2 then list[#list+1]=copy(d) end
  end
  return by_distance(list,p)
end

-- An entry leaves the queue once old, with its question decided, and the tick
-- of a base's call once it may call again.
local function prune(st,tick)
  for _,base in ipairs(ordered.keys(st.called)) do
    if tick-st.called[base]>=BASE_COOLDOWN then st.called[base]=nil end
  end
  for i=#st.queue,1,-1 do
    if tick-st.queue[i].tick>=OPEN and st.queue[i].question~='open' then table.remove(st.queue,i) end
  end
end

-- A player defense died (on_entity_died): the breach entry when a wave
-- witnessed it, else nil. The entry is queued unless the witness's base
-- called within 600 ticks or the queue holds 16 entries.
function breach.record(event)
  local e=event.entity
  local waves=storage.fed_waves
  if not (waves and next(waves.records) and contacts.player_defense(e)) then return end
  local wave,unit=witness(event)
  if not wave then return end
  local tick=event.tick
  local p=point(e.position)
  local near=standing_at(e,unit)
  local own=notes.of(wave)
  for _,d in ipairs(own.defenses) do
    if d.id==e.unit_number and not d.destroyed then d.destroyed,own.sightings_changed=tick,true end
  end
  if not (WALLS[e.type] and filed(own,p)) then
    local kept={}
    for id in pairs(near) do kept[id]=true end
    own.breaches=intel.merge_breaches(own.breaches,{{position=point(p),tick=tick,type=e.type,near=kept}})
  end
  local st=breach.state()
  prune(st,tick)
  local entry={position=p,tick=tick,type=e.type,dead=e.unit_number,wave=wave.id,base=wave.base,turrets=seen_near(wave,p),near=near,
    waves=0,assigned={}}
  local last
  if wave.base then last=st.called[wave.base] else last=wave.called end
  if #st.queue<QUEUE and not (last and tick-last<BASE_COOLDOWN) then
    st.next_id=st.next_id+1
    entry.id=st.next_id
    st.queue[#st.queue+1]=entry
    if wave.base then st.called[wave.base]=tick else wave.called=tick end
  end
  return entry
end

-- A turret seen standing at the breach spot after the breach that did not
-- stand there when it opened, in the book.
local function rebuilt(book,b)
  for _,d in ipairs(book and book.defenses or {}) do
    if bases.standing(d) and d.seen>b.tick and not (b.near and b.near[d.id]) and dist2(d.position,b.position)<=SPOT^2 then
      return true
    end
  end
  return false
end

local function book_of(s,base)
  local b=bases.get(s,base)
  return b and b.book
end

-- The base knows the breach as a trap: it sends no wave there.
local function trapped(s,base,entry)
  local book=book_of(s,base)
  return book~=nil and traps.at(book,entry.position)~=nil
end

-- The entry takes waves while young and while the base's book shows no
-- turret rebuilt at its spot, nor a trap.
local function open(s,base,entry,tick)
  return tick-entry.tick<OPEN and entry.waves<PER_ENTRY and not rebuilt(book_of(s,base),entry) and not trapped(s,base,entry)
end

-- The nearest open queue entry within the call radius (by the rules'
-- difficulty) of the position, as the base's book knows it (ties to the
-- older entry); nil when none.
function breach.open_near(s,base,position,tick,rules)
  local st=storage.fed_breaches
  if not st then return end
  local radius=notes.call_radius[rules.difficulty]
  local best,nearest
  for _,entry in ipairs(st.queue) do
    local d=dist2(entry.position,position)
    if d<=radius^2 and open(s,base,entry,tick) and (not best or d<nearest) then best,nearest=entry,d end
  end
  return best
end

-- True when p lies within 24 tiles of the straight walk from one point to
-- the other.
function breach.near_walk(p,from,to) return exposure.dist2(p,from,to)<=NEAR^2 end

-- The breaches the book holds open, in book order, at the places that near(position)
-- accepts.
local function open_breaches(book,near,tick)
  local list={}
  for _,b in ipairs(book.breaches or {}) do
    if b.tick<=tick and tick-b.tick<bases.memory_ticks and near(b.position) and not rebuilt(book,b) then
      list[#list+1]=b
    end
  end
  return list
end

-- Those within 24 tiles of the straight walk from one point to the other that count as
-- weak points: no traps.
function breach.weak_points(book,from,to,tick)
  local list={}
  for _,b in ipairs(open_breaches(book,function(p) return breach.near_walk(p,from,to) end,tick)) do
    if not traps.at(book,b.position) then list[#list+1]=b end
  end
  return list
end

-- The side of q seen from a unit walking from one point through p.
local function side(from,p,q)
  local cross=(p.x-from.x)*(q.y-p.y)-(p.y-from.y)*(q.x-p.x)
  return cross<0 and 'left' or 'right'
end

-- The witness's seen turrets around the breach, left and right of its
-- approach.
local function sides(wave,entry)
  local from=wave.staging or wave.origin
  local left,right=0,0
  for _,t in ipairs(entry.turrets) do
    if side(from,entry.position,t.position)=='left' then left=left+1 else right=right+1 end
  end
  return left,right
end

-- The witness's default move.
function breach.default(wave,entry)
  if 2*wave.slots>=(wave.dispatch_slots or wave.slots) then return 'push' end
  local left,right=sides(wave,entry)
  if left==0 and right==0 then return 'push' end
  if left>0 and (right==0 or left<=right) then return 'widen-left' end
  return 'widen-right'
end

-- The witness's moves for the breach question: widening only toward a
-- side with a seen turret, holding only once dispatched.
function breach.moves(wave,entry)
  local left,right=sides(wave,entry)
  local ids={}
  if left>0 then ids[#ids+1]='breach:widen-left' end
  if right>0 then ids[#ids+1]='breach:widen-right' end
  ids[#ids+1]='breach:push'
  if wave.sent then ids[#ids+1]='breach:hold' end
  return ids
end

-- The label of a move: the seen turrets on its side, or the slots the
-- witness has left of its dispatch.
function breach.label(wave,entry,id)
  local move=MOVES[id]
  if move=='left' or move=='right' then
    local left,right=sides(wave,entry)
    local n=move=='left' and left or right
    return string.format('Widen the breach to the %s, where %d seen turret%s',move,n,n==1 and ' stands' or 's stand')
  end
  local slots=math.floor(wave.slots)..(wave.dispatch_slots and ' of '..math.floor(wave.dispatch_slots) or '')..' slots'
  return (move=='push' and 'Push through the breach with ' or 'Hold outside the breach with ')..slots
end

-- The wave learns the told turrets: the newer sighting per turret, and a
-- destroyed mark of its own stands unless the kept sighting is newer.
local function learn(wave,turrets)
  local own=notes.of(wave)
  local marks,told={},{}
  for _,d in ipairs(own.defenses) do
    if d.destroyed then marks[d.id]=d.destroyed end
  end
  for i,d in ipairs(turrets) do told[i]=copy(d) end
  own.defenses=bases.merge(own.defenses,told,intel.trip_defenses,'seen',function(row) return row.id end)
  for _,d in ipairs(own.defenses) do
    local mark=marks[d.id]
    if mark and d.seen<=mark then d.destroyed=mark end
  end
end

-- A copy of a wave's breach state for another wave (a split half): every field,
-- its tables copied.
function breach.copy(b)
  local done={}
  for id in pairs(b.done) do done[id]=true end
  return {entry=b.entry,point=point(b.point),from=point(b.from),tick=b.tick,type=b.type,near=b.near,done=done,pushed=b.pushed,
    holding=b.holding,own=b.own}
end

local function begin(wave,entry,from,tick)
  wave.breach={entry=entry.id,point=point(entry.position),from=point(from),tick=entry.tick,type=entry.type,near=entry.near,done={}}
  wave.redirected=tick
  learn(wave,entry.turrets)
end

-- The turrets the wave sees standing within 24 tiles of its breach,
-- nearest the breach first: with fresh, only those it has not attacked yet.
local function standing(wave,b,fresh)
  local list={}
  for _,d in ipairs(notes.of(wave).defenses) do
    if not d.destroyed and not (fresh and b.done[d.id]) and dist2(d.position,b.point)<=NEAR^2 then list[#list+1]=d end
  end
  return by_distance(list,b.point)
end

-- The turrets the wave widens at, in its order: those it sees standing
-- within 24 tiles of its breach and has not attacked, by the length of its
-- walk to each from where it stands inside the reach of the other turrets
-- it sees standing, then nearest the breach, then the lower id.
local function widen_order(wave,b)
  local list,all=standing(wave,b,true),{}
  for _,d in ipairs(notes.of(wave).defenses) do
    if not d.destroyed then all[#all+1]=d end
  end
  local from=point(wave.group.position)
  local cost={}
  for _,t in ipairs(list) do
    local others={}
    for _,d in ipairs(all) do
      if d.id~=t.id then others[#others+1]=d end
    end
    cost[t.id]=exposure.length(others,{from,t.position})
  end
  table.sort(list,function(p,q)
    if cost[p.id]~=cost[q.id] then return cost[p.id]<cost[q.id] end
    local dp,dq=dist2(p.position,b.point),dist2(q.position,b.point)
    if dp~=dq then return dp<dq end
    return p.id<q.id
  end)
  return list
end

-- Where the wave pushes: its goal, which for a called wave must lie behind the
-- line, else the nearest card of its notes behind it (ties to the lower id), else
-- 32 tiles inward along its approach. Without an approach (it came from the breach
-- itself) it pushes at the breach. The second value is true for its own goal.
local function push_point(wave,b)
  local goal=wave.target and wave.target.kind~='breach' and wave.target.goal
  if goal and b.own then return point(goal),true end
  local dx,dy=b.point.x-b.from.x,b.point.y-b.from.y
  local length=math.sqrt(dx*dx+dy*dy)
  if length<1 then return point(b.point) end
  local function behind(g) return (g.x-b.point.x)*dx+(g.y-b.point.y)*dy>0 end
  if goal and behind(goal) then return point(goal),true end
  local cards={}
  for _,card in ipairs(notes.of(wave).cards) do
    if behind(card.position) then cards[#cards+1]=card end
  end
  local best=by_distance(cards,b.point)[1]
  if best then return point(best.position) end
  return {x=b.point.x+dx/length*INWARD,y=b.point.y+dy/length*INWARD}
end

local function push(wave)
  wave.breach.pushed=true
  local p,own=push_point(wave,wave.breach)
  if own then wave.breach_sector=nil end
  return {kind='push',position=p}
end

local HOLD={kind='hold'}

-- The first standing turret in the wave's widen order not yet taken by
-- another wave of the entry (on the side, when one is named); nil when none.
local function free(wave,entry,which)
  local b=wave.breach
  for _,t in ipairs(widen_order(wave,b)) do
    if not entry.assigned[t.id] and (not which or side(b.from,b.point,t.position)==which) then return t end
  end
end

-- The wave's first breach order: the first free turret (on the side, when
-- one is named); with none left while a seen turret stands, it waits at the
-- breach; else the push.
local function aim(wave,entry,which)
  local b=wave.breach
  local t=free(wave,entry,which)
  if t then
    b.done[t.id]=true
    entry.assigned[t.id]=true
    return {kind='widen',position=point(t.position)}
  end
  if standing(wave,b)[1] then return {kind='wait',position=point(b.point)} end
  return push(wave)
end

-- The witness's order for its move (a breach menu id); an unknown move,
-- and a side with no free turret left, take the default.
function breach.order(wave,entry,move,tick)
  local kind=MOVES[move]
  begin(wave,entry,wave.staging or wave.origin,tick)
  wave.breach.own=true
  if not kind or ((kind=='left' or kind=='right') and not free(wave,entry,kind)) then
    kind=MOVES['breach:'..breach.default(wave,entry)]
  end
  if kind=='push' then return push(wave) end
  if kind=='hold' then
    wave.breach.holding=true
    return HOLD
  end
  return aim(wave,entry,kind)
end

-- A wave goes to the open entry, called or by its default order (5.2.3): the way its
-- base sends it.
function breach.join(wave,entry,tick)
  begin(wave,entry,wave.group.position,tick)
  wave.way={position=point(entry.position),slots=wave.slots}
  wave.breach_sector=contacts.sector(entry.position)
  entry.waves=entry.waves+1
  return aim(wave,entry)
end

-- The place of the wave's last strike. The attacks on what it left standing (ruling
-- T37-9) name none.
function breach.struck(wave)
  for i=#wave.steps,1,-1 do
    if wave.steps[i].destination then return wave.steps[i].destination end
  end
end

-- The wave's next order after its breach order ended, as its members see it
-- now: a hold renewed while the breach is young, the first standing turret
-- of its widen order it has not attacked, a hold while turrets it attacked
-- still stand and the breach is young, the push once none stands; nil after that
-- or once the breach is old.
function breach.next(s,wave,tick)
  local b=wave.breach
  if b.pushed then return end
  local young=tick-b.tick<OPEN
  if b.holding then
    if young then return HOLD end
    b.holding=nil
  end
  if notes.of(wave).scanned~=tick then notes.observe(s,wave,tick) end
  local t=widen_order(wave,b)[1]
  if t then
    b.done[t.id]=true
    return {kind='widen',position=point(t.position)}
  end
  if standing(wave,b)[1] then
    if young then return HOLD end
    return
  end
  return push(wave)
end

-- The wave is in focus fire: out at its target with a step ahead that attacks
-- a turret still standing, not a building it razes. What falls just now (dead)
-- stands until its death is reported.
local function suppresses(wave,dead)
  if wave.phase~='dispatched' then return false end
  for i=wave.step,#wave.steps do
    local step=wave.steps[i]
    if step.type=='attack' and not step.raze and step.target_id~=dead and seen_turret.find(step.target_id,step) then return true end
  end
  return false
end

-- How far q lies behind p as seen from a point.
local function depth(from,p,q)
  local length=math.sqrt(dist2(from,p))
  return length>0 and ((q.x-p.x)*(p.x-from.x)+(q.y-p.y)*(p.y-from.y))/length or 0
end

-- The holes the base knows at the places that near(position, width) accepts, as
-- {position, width, breach=}: its breaches, the gaps its scouts filed and its traps. The
-- width is 0 where it is not known.
local function known(book,near,tick)
  local list={}
  for _,row in ipairs(open_breaches(book,function(p) return near(p,0) end,tick)) do
    list[#list+1]={position=row.position,width=0,breach=row}
  end
  for _,row in ipairs(book.weak_points or {}) do
    -- Without a span it is an open target, not a gap.
    if row.span>0 and near(row.position,row.span) then list[#list+1]={position=row.position,width=row.span} end
  end
  for _,row in ipairs(book.traps or {}) do
    if near(row.position,0) then list[#list+1]={position=row.position,width=0} end
  end
  return list
end

-- The hole the base of the wave knows and the walk along the points leads through, at
-- most 6 tiles beside its width: the nearest to it (ties to the first), less those the
-- wave saw closed; nil when none.
function breach.led(s,wave,points,tick)
  local base=bases.get(s,wave.base)
  local best,off
  for i=1,base and #points-1 or 0 do
    local from,to=points[i],points[i+1]
    local function on_way(p,width)
      return exposure.dist2(p,from,to)<=(width/2+crossing.beside)^2 and depth(from,p,to)>SPOT
    end
    for _,place in ipairs(known(base.book,on_way,tick)) do
      local d=exposure.dist2(place.position,from,to)
      if not (place.breach and intel.closed(wave.notes or {},place.breach)) and (not best or d<off) then best,off=place,d end
    end
  end
  return best and point(best.position)
end

-- Every slot of a wave that is neither inside nor on its way home, from its adoption on:
-- where it walks (wave.track, line_crossing), judged=true once breach.passed looked at it
-- as it is.
function breach.track(wave)
  local track=wave.track or {}
  wave.track=track
  if crossing.note(track,wave.group.position) then track.judged=nil end
end

-- The places within 30 tiles of the box the wave's track lies in, as a test of a place.
local function around(track)
  local left,right,top,bottom=math.huge,-math.huge,math.huge,-math.huge
  for _,q in ipairs(track) do
    left,right,top,bottom=math.min(left,q.x),math.max(right,q.x),math.min(top,q.y),math.max(bottom,q.y)
  end
  return function(p) return p.x>=left-OFF and p.x<=right+OFF and p.y>=top-OFF and p.y<=bottom+OFF end
end

-- The squared distance from p to the wave's track.
local function off_track(track,p)
  local best=dist2(p,track[1])
  for i=1,#track-1 do best=math.min(best,exposure.dist2(p,track[i],track[i+1])) end
  return best
end

-- The way the wave came in (ruling T37-11, wave.inside), or nil while it is not inside.
-- Its track crossed a line within 30 tiles of a hole it knows: the one it was called to,
-- those of its own notes and those its base knows, the gaps its scouts filed and its
-- traps included. It may learn of the hole long after. The nearest 3 to the track are
-- looked at. Of them it came in through the first whose width it crossed the line in;
-- else it is inside through some other hole of that line, which is evidence for none
-- (beside=true). A wave in focus fire is still at the line, but not one that leaves for it
-- now (leaves), which is looked at anew. A breach goes into the wave's notes as it was open
-- now (ruling T37-13).
function breach.passed(s,wave,tick,leaves)
  breach.track(wave)
  local track=wave.track
  if not leaves and (track.judged or suppresses(wave)) then return end
  track.judged=true
  if leaves then track.from=track.from or point(track[#track]) end
  local base,own=bases.get(s,wave.base),notes.of(wave)
  local places,close,off={},around(track),{}
  local function near(p)
    off[p]=close(p) and off_track(track,p)
    return off[p] and off[p]<=OFF^2
  end
  local function add(row,p)
    if near(p) then places[#places+1]={position=p,width=0,breach=row} end
  end
  if wave.breach then add(wave.breach,wave.breach.point) end
  for _,row in ipairs(own.breaches) do add(row,row.position) end
  for _,place in ipairs(base and known(base.book,near,tick) or {}) do places[#places+1]=place end
  for i,place in ipairs(places) do place.off,place.index=off[place.position],i end
  table.sort(places,function(a,b) return a.off<b.off or a.off==b.off and a.index<b.index end)
  local beside
  for i=1,math.min(#places,LOOKS) do
    local how,at=crossing.of(track,places[i])
    if how=='through' then
      local p,hole=point(places[i].position),places[i].breach
      if hole then own.breaches=intel.merge_breaches(own.breaches,{{position=p,tick=tick,type=hole.type,near=hole.near}}) end
      return {position=point(p),tick=tick,slots=wave.slots}
    end
    beside=beside or how and at
  end
  return beside and {position=beside,tick=tick,slots=wave.slots,beside=true}
end

-- The wave can take an order of the breach entry now: on its way to or at its
-- staging point or out at a target, not inside, not in focus fire, and not
-- redirected within 1,800 ticks.
function breach.callable(wave,entry,tick)
  return wave.group.valid and CALLED[wave.phase] and not wave.release_due and not wave.clutch and not wave.reserve
    and not wave.inside and next(wave.members)~=nil and not (wave.redirected and tick-wave.redirected<WAVE_COOLDOWN)
    and not suppresses(wave,entry.dead)
end

-- The witnesses that were asked take their move once it is decided. Then
-- the next queue entry not yet called is processed, at most one per 60
-- ticks: its witness takes its move unless it was asked, and the called
-- waves their orders. Returns the orders as {wave=, order=} in that
-- sequence. decide(wave, entry, tick) (wave_decisions) gives a witness's
-- move, nil for the default, and true as its second value while the reply
-- may come. An entry the witness's base book shows closed calls nobody, and
-- one that is old or rebuilt takes no witness either.
function breach.update(s,tick,rules,decide)
  local st=breach.state()
  local records=storage.fed_waves and storage.fed_waves.records or {}
  local result={}
  local function witness_order(entry,move)
    local wave=records[entry.wave]
    if wave and breach.callable(wave,entry,tick) then result[#result+1]={wave=wave,order=breach.order(wave,entry,move,tick)} end
  end
  for _,entry in ipairs(st.queue) do
    if entry.question=='open' then
      local move,waiting=decide(records[entry.wave],entry,tick)
      if not waiting then
        entry.question='decided'
        if tick-entry.tick<OPEN and not rebuilt(book_of(s,entry.base),entry) then witness_order(entry,move) end
      end
    end
  end
  prune(st,tick)
  if st.processed and tick-st.processed<PROCESS then return result end
  local entry
  for _,e in ipairs(st.queue) do
    if not e.called then entry=e break end
  end
  if not entry then return result end
  st.processed,entry.called=tick,tick
  if not open(s,entry.base,entry,tick) then return result end
  local witness_wave=records[entry.wave]
  if not entry.question and witness_wave and breach.callable(witness_wave,entry,tick) then
    witness_order(entry,(decide(witness_wave,entry,tick)))
  end
  local radius=notes.call_radius[rules.difficulty]
  local near={}
  for _,id in ipairs(ordered.keys(records)) do
    local wave=records[id]
    if wave~=witness_wave and breach.callable(wave,entry,tick) and not trapped(s,wave.base,entry) and dist2(wave.group.position,entry.position)<=radius^2 then
      near[#near+1]={wave=wave,id=id,position=wave.group.position}
    end
  end
  for _,row in ipairs(by_distance(near,entry.position)) do
    if entry.waves>=PER_ENTRY then break end
    result[#result+1]={wave=row.wave,order=breach.join(row.wave,entry,tick)}
  end
  return result
end

return breach
