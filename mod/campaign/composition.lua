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
--   - heading: the compass direction of the approach, for the labels.
-- * The presets (5.5.2), in table order. Each is offered when its witnessed
--   condition holds, the nests' mix always. Deaths are recent while their
--   decayed count reaches 0.5: one death stays recent for one half-life.
-- * Ranking (5.5.3, 5.5.5): every two consecutive failures of a preset at
--   the front move it one round back; within a round, more recent successes
--   at the front go first, then the table order, in which the shield that fits
--   more than half of the seen turrets goes before the siege line. Two failures of the top
--   preset so put the second first until it fails twice too or a wave
--   succeeds, which ends every run (brood_trials).
-- * The menu: the three best-ranked offered presets besides the nests' mix
--   that the swarm may field now, plus the nests' mix, in rank order, each
--   labelled with its witnessed reason in numbers and in words (5.9.3: the
--   turrets, and the share that speaks for a shield). A preset can be fielded while one of
--   its roles has a fielded tier. Ids are mix:<base>:<preset>; the default is
--   the first option. Its front is the sector of the base's default target.
-- * A role's fielded tier is its highest tier that the fairness rule fields now
--   (tech.allowed: the evolution unlock, tier 5 only on Nightmare, a counter for
--   every hostile force). It holds for the normal spitter's vanilla tiers as for
--   the Director's own units; only the nests' mix hatches vanilla units as nests do.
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
local words=require('inference.number_words')
local composition={}

local NESTS,RECENT,MENU='nests',0.5,3

-- Shares per role id (fed-roles); the nests' mix hatches the base's own
-- spawn by evolution (brood.assault_spawn).
composition.PRESETS={
  {id='shore',name='Shore',shares={artillery=.5,spitter=.5}},
  {id='siege-line',name='Siege line',shares={tank=.4,artillery=.35,spitter=.25}},
  {id='flood',name='Flood',shares={swarm=.6,runner=.4}},
  {id='laser-shield',name='Laser shield',shares={mirror=.5,tank=.3,swarm=.2}},
  {id='fire-shield',name='Fire shield',shares={ceramic=.5,tank=.3,runner=.2}},
  {id=NESTS,name="Nests' mix"},
}
local order={}
for i,preset in ipairs(composition.PRESETS) do order[preset.id]=i end

local COMPASS={'east','south-east','south','south-west','west','north-west','north','north-east'}
local function heading(from,to)
  local turn=math.atan2(to.y-from.y,to.x-from.x)/(math.pi/4)
  return COMPASS[math.floor(turn+0.5)%8+1]
end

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
  local p={heading=heading(home.anchor,target.goal),turrets={},exposure=0,walls=false,water=false,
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
local function rounded(x) return math.floor(x+0.5) end
local function listing(parts)
  if #parts<2 then return parts[1] end
  return table.concat(parts,', ',1,#parts-1)..' and '..parts[#parts]
end

-- The seen turrets by name, most first: "3 gun turrets", "2 laser turrets",
-- each noun after the adjective when one is given.
local function seen_turrets(p,adjective)
  local by_noun,nouns={},{}
  for class,n in pairs(p.turrets) do
    local noun=NOUNS[class] or 'other turret'
    if not by_noun[noun] then nouns[#nouns+1]=noun end
    by_noun[noun]=(by_noun[noun] or 0)+n
  end
  table.sort(nouns,function(a,b) return by_noun[a]>by_noun[b] or (by_noun[a]==by_noun[b] and a<b) end)
  local parts={}
  for i,noun in ipairs(nouns) do parts[i]=count(by_noun[noun],(adjective or '')..noun) end
  return parts
end

-- The picture's seen turrets for a wave's menu: "3 seen gun turrets and 1
-- seen laser turret", or "no seen turrets".
function composition.seen(p)
  local parts=seen_turrets(p,'seen ')
  if #parts==0 then return 'no seen turrets' end
  return listing(parts)
end

local function shield(p,class,weapon,damage,killer)
  local parts,share={},nil
  if turret_share(p,class) then
    parts[#parts+1]=string.format('%s are %d of %d seen turrets',weapon,p.turrets[class],p.exposure)
    share=words.share(p.turrets[class],p.exposure)
  end
  if kill_share(p,damage) then
    -- The share holds, so the kills name at least one of the recent losses.
    parts[#parts+1]=string.format('%s killed %d of %d recent losses',killer,math.max(1,rounded(p.kills[damage])),
      rounded(p.deaths))
    share=share or words.share(p.kills[damage],p.deaths)
  end
  return table.concat(parts,' and '),weapon..': '..share..' of them'
end

-- Per preset its witnessed reason and the words for it.
local reasons={
  shore=function() return 'water seen' end,
  ['siege-line']=function(p)
    local parts=seen_turrets(p)
    if p.walls then parts[#parts+1]='walls' end
    return listing(parts)..' seen',
      'turrets: '..words.turrets(p.exposure)..'; guns: '..words.share(p.turrets.gun or 0,p.exposure)
  end,
  flood=function(p)
    return (seen_turrets(p)[1] or 'no turrets')..' seen and no recent losses','turrets: '..words.turrets(p.exposure)
  end,
  ['laser-shield']=function(p) return shield(p,'laser','lasers','laser','lasers') end,
  ['fire-shield']=function(p) return shield(p,'flame','flamethrowers','fire','fire') end,
}

local function label(preset,p)
  if preset.id==NESTS then return "Nests' mix: the base's own spawn by evolution" end
  local reason,word=reasons[preset.id](p)
  return preset.name..': '..reason..' at the '..p.heading..' approach'..(word and ' ('..word..')' or '')
end

-- The unit of each role's fielded tier, looked up once per role.
local function fielded_tiers()
  local allowed=tech.allowed(game.forces.enemy)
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

-- The composition menu of the base for its next wave, at the front of its
-- default target: the options in rank order, the default option's id and
-- that front (the target's sector, nil without a witnessed target), from one
-- reading of the base's targets. A base without a witnessed target, or with
-- no preset the swarm may field, is offered the nests' mix alone.
function composition.options(s,base,tick)
  local home=bases.get(s,base)
  local target=home and targets.candidates(s,base,tick)[1]
  local picture=target and composition.approach(s,home,target,targets.seen(s,base),tick)
  local ranked=picture and composition.ranked(s,base,target.sector,picture,tick) or {NESTS}
  local options,others,tier_of={},0,nil
  for _,id in ipairs(ranked) do
    local preset=composition.PRESETS[order[id]]
    local offer=id==NESTS
    if not offer and others<MENU then
      tier_of=tier_of or fielded_tiers()
      offer=fieldable(preset,tier_of)
      if offer then others=others+1 end
    end
    if offer then options[#options+1]={id='mix:'..base..':'..id,preset=id,label=label(preset,picture)} end
  end
  return options,options[1].id,target and target.sector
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

-- A wave of the base went at the front with the preset: outcome "success"
-- when it destroyed a target, "failure" when it was destroyed or regrouped
-- without one (5.5.5). Returns whether the trial was kept.
function composition.record(s,base,front,preset,outcome,tick)
  if not order[preset] or not bases.get(s,base) then return false end
  return trials.record(base,front,preset,outcome,tick)
end

return composition
