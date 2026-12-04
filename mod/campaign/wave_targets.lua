-- The default order (spec 5.2.3): where a wave goes, decided from its base's
-- book in the adoption tick, without a model call.
--
-- 1. A breach in reach (5.2.6): an open breach queue entry within the call
--    radius of the wave, which the wave joins.
-- 2. A new weaker outpost (5.2.8): a current card of an outpost. The
--    book's cards chained within 32 tiles of each other form one outpost,
--    old cards included. It is flagged when every one of its cards lies
--    more than 64 tiles from every card outside it and every defense
--    sighting the book holds (destroyed turrets are still knowledge), and
--    none lies inside a seen turret's reach. The flag is computed on read
--    (targets.outpost), so a turret seen there later clears it. A sector
--    holding a card of a flagged outpost holds only cards of that outpost,
--    so its card carries the flag. An outpost goes first while the decayed
--    deaths in its sector are fewer than half the slots of the wave
--    choosing; among outposts the sector order of step 3 holds. With more
--    deaths it ranks as a sector, where its deaths already weigh, and so
--    does a lured card.
-- 3. The weakest witnessed sector. Among the base's cards seen within 36,000
--    ticks, every 32-tile sector (contacts.sector) is represented by its card
--    of the highest purpose rank, then nearest the base anchor, then the lowest
--    id. Its score is the seen turrets whose reach the walk from the anchor to
--    that card enters (trail.exposure over the book's defense sightings not
--    marked destroyed) + 0.5 x the sector's recent deaths (death memory), or the
--    slots lost in the traps the walk enters when those are more, - 2
--    when a filed weak point leads to the card: the scout's weak point the
--    card was seen through, or a breach the book holds as a weak point
--    within 24 tiles of the walk, neither a trap (ruling T37-12). The lowest score goes
--    first; ties go to the higher purpose rank, the nearer goal, the lower card id. A
--    lured card (5.7.6: alone and unguarded near a spot where a unit found nothing
--    else, targets.lured) comes after every other: it stands for its sector, and is a
--    target, only when nothing else is left. A sector a wave of the base could not walk
--    to, or attacked without headway, in the last 18,000 ticks comes last of all
--    (rulings T37-2 and T37-15): no path is checked in advance.
-- 4. No witnessed target (no current card, or no base): the wave marches the
--    pollution trail (wave_trail).
--
-- A wave that comes to its staging point or leaves it, and was not sent yet, takes its
-- target anew when another one ahead of it in this order has become clearly weaker
-- (targets.weaker): its own score is at least twice the other's and 3 more. So it needs
-- as much news again to turn back. The target the operation model chose stays, and so
-- does the one its plan strikes instead.
--
-- A target is {kind="breach"|"sector"|"trail"|"further", card=, sector=, goal=,
-- score=, seen_turrets=, deaths=, last="lured"|"unreachable"|nil}; a breach
-- target holds its queue entry's id in entry=, a further one is where a wave goes on
-- after its plan (wave_orders.further), and a trail target before any
-- sighting only its kind. At the end of a march it may be a turret's place:
-- sector and goal without a card. A sector target is a card taken from the
-- book, an outpost's included, so the sector retarget (R90, cycle.retarget)
-- keeps or turns both alike.
-- Arguments named base are base ids.
local bases=require('field.bases')
local trail=require('field.trail')
local contacts=require('field.contact_map')
local deaths=require('campaign.death_memory')
local breach=require('field.breach')
local traps=require('field.traps')
local targets={card_ticks=36000,unreachable_ticks=18000,death_weight=0.5,weak_point=2,outpost_gap=64,outpost_chain=32}
-- The margin of a clearly weaker target.
local WEAKER_TIMES,WEAKER_MORE=2,3

local CARD_TICKS,DEATH_WEIGHT,WEAK_POINT=targets.card_ticks,targets.death_weight,targets.weak_point
local OUTPOST_GAP,OUTPOST_CHAIN=targets.outpost_gap,targets.outpost_chain

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

local function current(card,tick) return card.seen<=tick and tick-card.seen<=CARD_TICKS end

-- The base's seen turrets: its defense sightings that count as standing.
local function standing(book)
  local list={}
  for _,d in ipairs(book.defenses or {}) do
    if bases.standing(d) then list[#list+1]=d end
  end
  return list
end

-- The seen turrets of the base, or none without a base.
function targets.seen(s,base_id)
  local base=bases.get(s,base_id)
  return base and standing(base.book) or {}
end

-- The book's cards that may be decoys, as a set of ids (contacts.lured).
function targets.lured(book,tick) return contacts.lured(book.cards or {},bases.lures(book,tick)) end

-- The card's outpost: the book's cards chained to it within 32 tiles, one
-- after another, the card included, and its members by id. Each card joins
-- once, so the work is bounded by the square of the book's cards.
local function cluster(cards,card)
  local list,member={card},{[card.id]=true}
  local i=1
  while list[i] do
    local p=list[i].position
    for _,other in ipairs(cards) do
      if not member[other.id] and distance(other.position,p)<=OUTPOST_CHAIN^2 then
        list[#list+1],member[other.id]=other,true
      end
    end
    i=i+1
  end
  return list,member
end

-- Whether a card of the list lies within 64 tiles of the position.
local function within_gap(list,p)
  for _,card in ipairs(list) do
    if distance(card.position,p)<=OUTPOST_GAP^2 then return true end
  end
  return false
end

-- The outpost flag against the given seen turrets, which may lie outside the book.
local function outpost(book,card,tick,turrets)
  if not current(card,tick) then return false end
  local list,member=cluster(book.cards or {},card)
  for _,other in ipairs(book.cards or {}) do
    if not member[other.id] and within_gap(list,other.position) then return false end
  end
  -- Every defense sighting counts here, destroyed or standing, so the
  -- coverage below only matters for turrets reaching beyond 64 tiles.
  for _,held in ipairs{book.defenses or {},turrets} do
    for _,d in ipairs(held) do
      if within_gap(list,d.position) then return false end
    end
  end
  for _,c in ipairs(list) do
    if trail.in_reach(turrets,c.position) then return false end
  end
  return true
end

-- A new weaker outpost (5.2.8): the card is current, every card of its
-- outpost lies more than 64 tiles from every card outside the outpost and
-- every defense sighting of the book, and no seen turret covers any of them.
-- The seen turrets are the book's, or for a wave those it counts as standing.
function targets.outpost(book,card,tick,seen) return outpost(book,card,tick,seen or standing(book)) end

-- The order of the sectors: those out of reach last, before them the lured
-- cards, then lower score, higher purpose rank, nearer goal, lower card id. Rows
-- carry unreachable, lured, score (nil while unscored), rank, distance, card.
local function before(a,b)
  if a.unreachable~=b.unreachable then return b.unreachable end
  if a.lured~=b.lured then return b.lured end
  if a.score~=b.score then return a.score<b.score end
  if a.rank~=b.rank then return a.rank>b.rank end
  if a.distance~=b.distance then return a.distance<b.distance end
  return a.card.id<b.card.id
end

-- The default order of the candidates: the outposts that keep first place
-- (rows marked first), then the rest, each part in the order of the sectors.
local function ahead(a,b)
  if a.first~=b.first then return a.first end
  return before(a,b)
end

-- A wave of the base could not walk to the sector, or made no headway there, within
-- 18,000 ticks.
local function unreachable(book,sector,tick)
  local row=book.unreachable and book.unreachable[sector]
  return row~=nil and tick-row.seen<targets.unreachable_ticks
end

-- Each sector's representative card among the base's current cards, by sector.
local function representatives(base,tick)
  local rows,lured={},targets.lured(base.book,tick)
  for _,card in ipairs(base.book.cards or {}) do
    if current(card,tick) then
      local sector=contacts.sector(card.position)
      local row={card=card,sector=sector,lured=lured[card.id] or false,unreachable=unreachable(base.book,sector,tick),
        score=0,rank=card.purpose_rank or 0,distance=distance(base.anchor,card.position)}
      local old=rows[sector]
      if not old or before(row,old) then rows[sector]=row end
    end
  end
  return rows
end

local function score(s,base,row,turrets,tick)
  local card,book,walk=row.card,base.book,{base.anchor,row.card.position}
  local seen=trail.exposure(turrets,walk)
  local dead=deaths.count(s,base.id,row.sector,tick)
  local gap=card.weak_point and trail.find_weak_point(book.weak_points or {},card.weak_point)
  local weak=gap and not traps.at(book,gap.position) or breach.weak_points(book,base.anchor,card.position,tick)[1]
  row.seen,row.dead,row.loss=seen,dead,math.max(dead,(traps.exposure(book,walk)))
  row.score=seen+DEATH_WEIGHT*row.loss-(weak and WEAK_POINT or 0)
end

-- The losses at an outpost and in the traps on the way there leave it open to a wave of
-- the given slots.
local function open(loss,slots) return 2*loss<slots end

-- The base's targets in the default order for a wave of the given slots:
-- an outpost keeps first place while the decayed deaths in its sector, or the slots lost
-- in the traps on the way, are fewer than half the slots. Without slots no wave
-- chooses, and the order is that of the sectors alone. The seen turrets are the
-- book's, or for a wave those it counts as standing.
function targets.candidates(s,base_id,tick,slots,seen)
  local base=bases.get(s,base_id)
  if not base then return {} end
  local turrets=seen or standing(base.book)
  local rows={}
  for _,row in pairs(representatives(base,tick)) do
    score(s,base,row,turrets,tick)
    row.first=slots~=nil and not (row.lured or row.unreachable) and open(row.loss,slots) and outpost(base.book,row.card,tick,turrets)
    rows[#rows+1]=row
  end
  table.sort(rows,ahead)
  local list={}
  for i,row in ipairs(rows) do
    list[i]={kind='sector',card=row.card,sector=row.sector,goal=point(row.card.position),score=row.score,
      seen_turrets=row.seen,deaths=row.dead,loss=row.loss,last=row.unreachable and 'unreachable' or row.lured and 'lured' or nil}
  end
  return list
end

-- The target that has become clearly weaker than the wave's own for the turrets the wave
-- counts as standing: the first in the default order ahead of it by the margin. A weak
-- point makes no sector weaker than an open one here.
function targets.weaker(s,wave,tick,seen)
  local ahead={}
  for _,c in ipairs(targets.candidates(s,wave.base,tick,wave.slots,seen)) do
    if c.sector==wave.target.sector then
      for _,other in ipairs(ahead) do
        if not other.last and c.score>=WEAKER_TIMES*math.max(other.score,0)+WEAKER_MORE then return other end
      end
      return
    end
    ahead[#ahead+1]=c
  end
end

-- Commit (5.2.7): every candidate has recent deaths and scores above twice its
-- seen turret count, so every sector the base knows is a killing ground. Its
-- waves hold to their full size or deadline (wave_decisions), then go at the
-- least-bad one. Lured cards and sectors out of reach do not count while there is
-- another candidate.
-- Returns false, or {outpost=the fewest losses at an outpost, nil without one}.
function targets.commit(s,base_id,tick)
  local list=targets.candidates(s,base_id,tick)
  if not list[1] then return false end
  for _,target in ipairs(list) do
    if (target.last~=nil)==(list[1].last~=nil) and (target.deaths<deaths.least or target.score<=2*target.seen_turrets) then return false end
  end
  local ground={}
  local book=bases.get(s,base_id).book
  for _,target in ipairs(list) do
    if not target.last and targets.outpost(book,target.card,tick) then
      ground.outpost=math.min(ground.outpost or target.loss,target.loss)
    end
  end
  return ground
end

-- Whether the commit binds a wave of the slots: an outpost it would go to
-- first is no killing ground.
function targets.bound(ground,slots)
  return ground~=false and not (ground.outpost and open(ground.outpost,slots))
end

-- The wave's target under the wave rules: a breach in reach, the first
-- candidate of its base for the wave's slots, or the pollution trail.
function targets.choose(s,wave,tick,rules)
  local entry=breach.open_near(s,wave.base,wave.group.position,tick,rules)
  if entry then return {kind='breach',entry=entry.id,sector=contacts.sector(entry.position),goal=point(entry.position)} end
  return targets.candidates(s,wave.base,tick,wave.slots)[1] or {kind='trail'}
end

return targets
