-- The default order (spec 5.2.3): where a wave goes, decided from its base's
-- book in the adoption tick, without a model call.
--
-- 1. A breach in reach (5.2.6): an open breach queue entry within the call
--    radius of the wave, which the wave joins. A Director clutch serves its
--    base's next wave and joins no breach.
-- 2. A new weaker outpost (5.2.8): a current card whose objective lies more
--    than 64 tiles from every other card and every defense sighting the
--    book holds (old cards and destroyed turrets are still knowledge) and
--    inside no seen turret's reach. The flag is computed on read
--    (targets.outpost), so a turret seen covering the card later clears it.
--    Such a card is alone in its 32-tile sector and is that sector's card:
--    outposts go first, among themselves in the sector order of step 3.
-- 3. The weakest witnessed sector. Among the base's cards seen within 36,000
--    ticks, every 32-tile sector (contacts.sector) is represented by its card
--    of the highest purpose rank, then nearest the base anchor, then the lowest
--    id. Its score is the seen turrets whose reach the walk from the anchor to
--    that card enters (trail.exposure over the book's defense sightings not
--    marked destroyed) + 0.5 x the sector's recent deaths (death memory) - 2
--    when a filed weak point leads to the card: the scout's weak point the
--    card was seen through, or a breach the book holds as a weak point
--    within 24 tiles of the walk. The lowest score goes first;
--    ties go to the higher purpose rank, the nearer goal, the lower card id.
-- 4. No witnessed target (no current card, or no base): the wave marches the
--    pollution trail (wave_trail).
--
-- A target is {kind="breach"|"sector"|"trail", card=, sector=, goal=,
-- score=, seen_turrets=, deaths=}; a breach target holds its queue entry's
-- id in entry=, and a trail target before any sighting only its kind. A
-- sector target is a card taken from the book, an outpost's included, so
-- the sector retarget (R90, cycle.retarget) keeps or turns both alike.
-- Arguments named base are base ids.
local bases=require('field.bases')
local trail=require('field.trail')
local contacts=require('field.contact_map')
local deaths=require('campaign.death_memory')
local breach=require('field.breach')
local targets={card_ticks=36000,death_weight=0.5,weak_point=2,outpost_gap=64}

local CARD_TICKS,DEATH_WEIGHT,WEAK_POINT=targets.card_ticks,targets.death_weight,targets.weak_point
local OUTPOST_GAP=targets.outpost_gap

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

local function current(card,tick) return card.seen<=tick and tick-card.seen<=CARD_TICKS end

-- The base's seen turrets: its defense sightings that no survivor saw destroyed.
local function standing(book)
  local list={}
  for _,d in ipairs(book.defenses or {}) do
    if not d.destroyed then list[#list+1]=d end
  end
  return list
end

-- The seen turrets of the base, or none without a base.
function targets.seen(s,base_id)
  local base=bases.get(s,base_id)
  return base and standing(base.book) or {}
end

-- A new weaker outpost (5.2.8): the card is current, its objective lies more
-- than 64 tiles from every other card and defense sighting of the book, and
-- no seen turret covers it.
function targets.outpost(book,card,tick)
  if not current(card,tick) then return false end
  local p=card.position
  for _,other in ipairs(book.cards or {}) do
    if other.id~=card.id and distance(other.position,p)<=OUTPOST_GAP^2 then return false end
  end
  for _,d in ipairs(book.defenses or {}) do
    if distance(d.position,p)<=OUTPOST_GAP^2 then return false end
  end
  return not trail.in_reach(standing(book),p)
end

-- The order of the sectors: lower score, higher purpose rank, nearer goal,
-- lower card id. Rows carry score (nil while unscored), rank, distance, card.
local function before(a,b)
  if a.score~=b.score then return a.score<b.score end
  if a.rank~=b.rank then return a.rank>b.rank end
  if a.distance~=b.distance then return a.distance<b.distance end
  return a.card.id<b.card.id
end

-- The default order of the candidates: outposts first, each part in the
-- order of the sectors.
local function ahead(a,b)
  if a.outpost~=b.outpost then return a.outpost end
  return before(a,b)
end

-- Each sector's representative card among the base's current cards, by sector.
local function representatives(base,tick)
  local rows={}
  for _,card in ipairs(base.book.cards or {}) do
    if current(card,tick) then
      local sector=contacts.sector(card.position)
      local row={card=card,sector=sector,score=0,rank=card.purpose_rank or 0,distance=distance(base.anchor,card.position)}
      local old=rows[sector]
      if not old or before(row,old) then rows[sector]=row end
    end
  end
  return rows
end

local function score(s,base,row,turrets,tick)
  local card=row.card
  local seen=trail.exposure(turrets,{base.anchor,card.position})
  local dead=deaths.count(s,base.id,row.sector,tick)
  local weak=card.weak_point and trail.find_weak_point(base.book.weak_points or {},card.weak_point)
    or breach.weak_point(base.book,base.anchor,card.position,tick)
  row.seen,row.dead=seen,dead
  row.score=seen+DEATH_WEIGHT*dead-(weak and WEAK_POINT or 0)
end

-- The sector's score, or nil when the base holds no current card in it.
function targets.sector_score(s,base_id,sector,tick)
  local base=bases.get(s,base_id)
  local row=base and representatives(base,tick)[sector]
  if not row then return end
  score(s,base,row,standing(base.book),tick)
  return row.score
end

-- The base's targets in the default order.
function targets.candidates(s,base_id,tick)
  local base=bases.get(s,base_id)
  if not base then return {} end
  local turrets=standing(base.book)
  local rows={}
  for _,row in pairs(representatives(base,tick)) do
    score(s,base,row,turrets,tick)
    row.outpost=targets.outpost(base.book,row.card,tick)
    rows[#rows+1]=row
  end
  table.sort(rows,ahead)
  local list={}
  for i,row in ipairs(rows) do
    list[i]={kind='sector',card=row.card,sector=row.sector,goal=point(row.card.position),score=row.score,
      seen_turrets=row.seen,deaths=row.dead}
  end
  return list
end

-- Commit (5.2.7): every candidate scores above twice its seen turret count,
-- so every sector the base knows has heavy deaths. The base still goes at the
-- least-bad one.
function targets.commit(s,base_id,tick)
  local list=targets.candidates(s,base_id,tick)
  for _,target in ipairs(list) do
    if target.score<=2*target.seen_turrets then return false end
  end
  return #list>0
end

-- The wave's target under the wave rules: a breach in reach, the first
-- candidate of its base, or the pollution trail.
function targets.choose(s,wave,tick,rules)
  local entry=not wave.clutch and breach.open_near(s,wave.base,wave.group.position,tick,rules)
  if entry then return {kind='breach',entry=entry.id,sector=contacts.sector(entry.position),goal=point(entry.position)} end
  return targets.candidates(s,wave.base,tick)[1] or {kind='trail'}
end

return targets
