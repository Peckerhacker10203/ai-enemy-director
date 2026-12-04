-- The front picture and the composition the AI chooses (spec 5.5.1-5.5.3,
-- 5.5.5). Arguments named base are base ids; a front is a target sector
-- (contacts.sector).
--
-- * The picture of a base's front holds only what its units witnessed on the
--   approach from the base anchor to the sector's target card (wave_targets:
--   its representative card, seen within 36,000 ticks):
--   - turrets: the book's defense sightings that no survivor saw destroyed
--     and whose reach that walk enters (trail.exposure), by class of the
--     generic reading (compat.weapons); exposure is their number. Vanilla
--     artillery covers no walk.
--   - walls: a wall or gate seen at a current card of the sector.
--   - water: the book holds a water note under the sector: book.water =
--     {[sector]={seen=tick}}, keyed by the target sector whose approach
--     witnesses saw cross water (Task 28 files it).
--   - deaths and kills: the sector's death memory, in all and by the damage
--     type that killed.
-- * The presets (5.5.2), in table order. Each is offered when its witnessed
--   condition holds, the nests' mix always. Deaths are recent while their
--   decayed count reaches 0.5: one death stays recent for one half-life.
-- * Ranking (5.5.3, 5.5.5): every two consecutive failures of a preset at
--   the front move it one round back; within a round, more recent successes
--   at the front go first, then the table order, in which the shield that fits
--   more than half of the seen turrets goes before the siege line. Two failures of the top
--   preset so put the second first until it fails twice too or a wave
--   succeeds, which ends every run (brood_trials).
-- * The choice: the best-ranked offered preset that the swarm may field now, the nests'
--   mix always. A preset can be fielded while one of its roles has a fielded tier. No
--   model is asked: code picks the best mix as well. Its front is the sector of the
--   base's default target.
-- * A role's fielded tier is its highest tier that the fairness rule fields now
--   (tech.allowed: the evolution unlock, tier 5 only on Nightmare, a counter for
--   every hostile force). It holds for the normal spitter's vanilla tiers as for
--   the Director's own units; only the nests' mix hatches vanilla units as nests do.
--   With the startup setting fed-role-units off no role has a fielded tier: every clutch
--   hatches the nests' mix.
-- * The clutch (5.5.4): the preset's share roles at their fielded tiers,
--   weighted by share; a role without a fielded tier drops out and the
--   others keep their shares among themselves. A preset none of whose roles
--   can be fielded now hatches the nests' mix (the spec leaves it open).
local trials=require('campaign.brood_trials')
local deaths=require('campaign.death_memory')
local targets=require('campaign.wave_targets')
local tech=require('campaign.brood_technology')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local trail=require('field.trail')
local weapons=require('compat.weapons')
local composition={}

local NESTS,RECENT='nests',0.5

-- Shares per role id (fed-roles); the nests' mix hatches the base's own
-- spawn by evolution (brood.assault_spawn).
composition.PRESETS={
  {id='shore',shares={artillery=.5,spitter=.5}},
  {id='siege-line',shares={tank=.4,artillery=.35,spitter=.25}},
  {id='flood',shares={swarm=.6,runner=.4}},
  {id='laser-shield',shares={mirror=.5,tank=.3,swarm=.2}},
  {id='fire-shield',shares={ceramic=.5,tank=.3,runner=.2}},
  {id=NESTS},
}
local order={}
for i,preset in ipairs(composition.PRESETS) do order[preset.id]=i end

local function class_of(d)
  local p=prototypes and prototypes.entity and prototypes.entity[d.name]
  return weapons.profile(p,d.name,d.type).class
end

-- A card's defense layout counts the walls and gates it saw at its objective.
local function walled(card)
  local walls=card.front and card.front:match('^G%d+L%d+F%d+W(%d+)')
  return walls~=nil and tonumber(walls)>0
end

-- The base's picture of the approach to the target, with the turrets given as
-- seen standing.
function composition.approach(s,home,target,turrets,tick)
  local sector,path=target.sector,{home.anchor,target.goal}
  local p={turrets={},exposure=0,walls=false,water=false,
    deaths=deaths.count(s,home.id,sector,tick),kills=deaths.by_type(s,home.id,sector,tick)}
  for _,d in ipairs(turrets) do
    if trail.exposure({d},path)==1 then
      local class=class_of(d)
      p.turrets[class]=(p.turrets[class] or 0)+1
      p.exposure=p.exposure+1
    end
  end
  for _,card in ipairs(home.book.cards or {}) do
    if walled(card) and card.seen<=tick and tick-card.seen<=targets.card_ticks
        and contacts.sector(card.position)==sector then p.walls=true end
  end
  p.water=home.book.water~=nil and home.book.water[sector]~=nil
  return p
end

-- The base's picture of the sector, or nil when the base holds no current
-- card there.
function composition.picture(s,base,sector,tick)
  local home=bases.get(s,base)
  if not home then return end
  for _,target in ipairs(targets.candidates(s,base,tick)) do
    if target.sector==sector then return composition.approach(s,home,target,targets.seen(s,base),tick) end
  end
end

local function recent(p) return p.deaths>=RECENT end
local function half(part,whole) return whole>0 and 2*part>=whole end
local function turret_share(p,class) return half(p.turrets[class] or 0,p.exposure) end
local function kill_share(p,damage) return recent(p) and half(p.kills[damage] or 0,p.deaths) end

local conditions={
  shore=function(p) return p.water end,
  ['siege-line']=function(p) return p.exposure>=3 or p.walls end,
  flood=function(p) return p.exposure<=1 and not recent(p) end,
  ['laser-shield']=function(p) return turret_share(p,'laser') or kill_share(p,'laser') end,
  ['fire-shield']=function(p) return turret_share(p,'flame') or kill_share(p,'fire') end,
  [NESTS]=function() return true end,
}

-- The presets whose witnessed condition holds, in table order.
function composition.offered(picture)
  local list={}
  for _,preset in ipairs(composition.PRESETS) do
    if conditions[preset.id](picture) then list[#list+1]=preset.id end
  end
  return list
end

local SHIELDS={['laser-shield']='laser',['fire-shield']='flame'}

-- The preset's place in the table order for the picture.
local function place(id,p)
  local class=SHIELDS[id]
  if class and conditions['siege-line'](p) and 2*(p.turrets[class] or 0)>p.exposure then return order['siege-line']-.5 end
  return order[id]
end

-- The offered presets in rank order.
function composition.ranked(s,base,front,picture,tick)
  local e=trials.evidence(base,front,tick)
  local function round(id) return math.floor((e.streaks[id] or 0)/2) end
  local list=composition.offered(picture)
  table.sort(list,function(a,b)
    if round(a)~=round(b) then return round(a)<round(b) end
    local x,y=e.successes[a] or 0,e.successes[b] or 0
    if x~=y then return x>y end
    return place(a,picture)<place(b,picture)
  end)
  return list
end

local NOUNS={gun='gun turret',laser='laser turret',flame='flamethrower turret',railgun='railgun turret',
  tesla='tesla turret'}
local function count(n,noun) return n..' '..noun..(n==1 and '' or 's') end
local function listing(parts)
  if #parts<2 then return parts[1] end
  return table.concat(parts,', ',1,#parts-1)..' and '..parts[#parts]
end

-- The picture's seen turrets by name for a wave's menu, most first: "3 seen gun
-- turrets and 1 seen laser turret", or "no seen turrets".
function composition.seen(p)
  local by_noun,nouns={},{}
  for class,n in pairs(p.turrets) do
    local noun=NOUNS[class] or 'other turret'
    if not by_noun[noun] then nouns[#nouns+1]=noun end
    by_noun[noun]=(by_noun[noun] or 0)+n
  end
  if #nouns==0 then return 'no seen turrets' end
  table.sort(nouns,function(a,b) return by_noun[a]>by_noun[b] or (by_noun[a]==by_noun[b] and a<b) end)
  local parts={}
  for i,noun in ipairs(nouns) do parts[i]=count(by_noun[noun],'seen '..noun) end
  return listing(parts)
end

-- The unit of each role's fielded tier, looked up once per role.
local function fielded_tiers()
  local allowed=settings.startup['fed-role-units'].value~='off' and tech.allowed(game.forces.enemy) or {}
  local found={}
  return function(role)
    if found[role]==nil then
      found[role]=false
      for tier=5,1,-1 do
        if allowed[role..'-'..tier] then
          found[role]=units.tier(role,tier)
          break
        end
      end
    end
    return found[role] or nil
  end
end

local function fieldable(preset,tier_of)
  for role in pairs(preset.shares) do
    if tier_of(role) then return true end
  end
  return false
end

-- The composition of the base's next clutch and the front it is chosen for (the
-- target's sector), from one reading of the base's targets. A base without a witnessed
-- target takes the nests' mix for no front.
function composition.choose(s,base,tick)
  local home=bases.get(s,base)
  local target=home and targets.candidates(s,base,tick)[1]
  if not target then return NESTS end
  local picture=composition.approach(s,home,target,targets.seen(s,base),tick)
  local tier_of=fielded_tiers()
  for _,id in ipairs(composition.ranked(s,base,target.sector,picture,tick)) do
    if id==NESTS or fieldable(composition.PRESETS[order[id]],tier_of) then return id,target.sector end
  end
end

-- The mix a clutch of the preset hatches now for brood.start_assault:
-- {{unit, w}}, each share role's fielded unit weighted by its share in
-- percent, largest share first (ties by role id). Nil for the nests' mix and
-- for a preset none of whose roles can be fielded: the clutch then hatches
-- the nests' own spawn.
function composition.clutch(preset)
  local shares=order[preset] and composition.PRESETS[order[preset]].shares
  if not shares then return end
  local tier_of=fielded_tiers()
  local mix={}
  for role,share in pairs(shares) do
    local name=tier_of(role)
    if name then mix[#mix+1]={unit=name,w=math.floor(share*100+0.5),role=role} end
  end
  if #mix==0 then return end
  table.sort(mix,function(a,b)
    if a.w~=b.w then return a.w>b.w end
    return a.role<b.role
  end)
  return mix
end

-- A wave of the base went at the front with the preset: outcome "success" when
-- it destroyed a target, "failure" when it was destroyed (5.5.5). Returns
-- whether the trial was kept.
function composition.record(s,base,front,preset,outcome,tick)
  if not order[preset] or not bases.get(s,base) then return false end
  return trials.record(base,front,preset,outcome,tick)
end

return composition
