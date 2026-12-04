-- The front picture and the composition the AI chooses (spec 5.5.1-5.5.3,
-- 5.5.5): a base sees a front only through what its units witnessed, is
-- offered the presets whose witnessed condition holds (the nests' mix
-- always), ranks them by that front's trial evidence and then by the table
-- order, and moves past a preset that failed there twice in a row.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={['fed-experience']={value=true}}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
prototypes=dofile('qa/lua/roles_fixture.lua').install(prototypes)
-- Fairness is stubbed: the role-tiers the swarm may field now, tier 1 of
-- every fighting role unless a case says otherwise. role_fairness_spec runs
-- tech.allowed on a built supply graph.
local allowed={}
for _,role in ipairs{'tank','runner','swarm','artillery','spitter','mirror','ceramic'} do allowed[role..'-1']=true end
local every_role=allowed
package.loaded['campaign.brood_technology']={allowed=function() return allowed end}
local composition=require('campaign.composition')
local decisions=require('campaign.wave_decisions')
local trials=require('campaign.brood_trials')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')

local function joined(list) return table.concat(list,',') end
local function ids(options)
  local list={}
  for i,o in ipairs(options) do list[i]=o.id end
  return joined(list)
end

-- One base (id 3) whose current card stands 200 tiles east of its anchor.
local s={nests={},index={}}
local SECTOR=contacts.sector({x=200,y=0})
local function card(id,x,y,front,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 0,
    purpose_rank=1,front=front}
end
local function sighting(id,name,kind,x,y,reach)
  return {id=id,name=name,type=kind,position={x=x,y=y},reach=reach,seen=0}
end
local function gun(id,x,y) return sighting(id,'gun-turret','ammo-turret',x,y or 5,18) end
local function laser(id,x,y) return sighting(id,'laser-turret','electric-turret',x,y or 5,24) end
local function flame(id,x,y) return sighting(id,'flamethrower-turret','fluid-turret',x,y or 5,30) end
local function front(o)
  o=o or {}
  storage={}
  local base={id=3,anchor={x=0,y=0},surface=1,members={},book={cards=o.cards or {card(60,200,0,o.walls and 'G0L0F0W1' or 'G0L0F0W0')},
    defenses=o.defenses or {},visits={},radars={},alarms={},connections={},water=o.water}}
  s.bases={[3]=base}
  return base
end
local function offered(tick) return joined(composition.offered(composition.picture(s,3,SECTOR,tick or 100))) end
local function ranked(tick)
  tick=tick or 100
  return joined(composition.ranked(s,3,SECTOR,composition.picture(s,3,SECTOR,tick),tick))
end

-- The presets and their shares (5.5.2), in table order.
do
  local expected={
    {'shore',{artillery=.5,spitter=.5}},
    {'siege-line',{tank=.4,artillery=.35,spitter=.25}},
    {'flood',{swarm=.6,runner=.4}},
    {'laser-shield',{mirror=.5,tank=.3,swarm=.2}},
    {'fire-shield',{ceramic=.5,tank=.3,runner=.2}},
    {'nests'}}
  assert(#composition.PRESETS==#expected,'the preset table has '..#composition.PRESETS..' rows')
  for i,row in ipairs(expected) do
    local preset=composition.PRESETS[i]
    assert(preset.id==row[1],'preset '..i..' is '..tostring(preset.id))
    if row[2] then
      local sum=0
      for role,share in pairs(preset.shares) do
        assert(row[2][role]==share,preset.id..' gives '..role..' '..share)
        sum=sum+share
      end
      for role in pairs(row[2]) do assert(preset.shares[role],preset.id..' lacks '..role) end
      assert(math.abs(sum-1)<1e-9,preset.id..' shares sum to '..sum)
    else
      assert(preset.shares==nil,'the nests\' mix is the base\'s own spawn, not shares')
    end
  end
end
print('PASS six presets with the shares of the table')

-- The picture holds only witnessed facts: the book's standing sightings on
-- the approach, by class, walls at the sector's card, the sector's water
-- notes and its death memory. A turret no unit saw, one seen destroyed and
-- one away from the approach are not counted.
do
  local book=front{walls=true,defenses={gun(1,45),gun(2,70),gun(3,95),gun(4,120),gun(5,145),gun(6,170)}}.book
  book.defenses[7]=gun(7,100,60)
  book.defenses[8]=gun(8,130,3)
  book.defenses[8].destroyed=50
  f.entity('ammo-turret','gun-turret',150,0,f.player)
  local p=composition.picture(s,3,SECTOR,100)
  assert(p.turrets.gun==6 and p.exposure==6,'the picture counts '..tostring(p.turrets.gun)..' guns, exposure '..p.exposure)
  local classes=0
  for _ in pairs(p.turrets) do classes=classes+1 end
  assert(classes==1,'the picture counts a class it did not see')
  assert(p.walls and not p.water and p.deaths==0 and next(p.kills)==nil and p.heading=='east','the picture is wrong')
  assert(offered()=='siege-line,nests',offered())
  local options,default=composition.options(s,3,100)
  assert(ids(options)=='mix:3:siege-line,mix:3:nests' and default=='mix:3:siege-line',ids(options))
  assert(options[1].label=='Siege line: 6 gun turrets and walls seen at the east approach (turrets: many; guns: nearly all)',options[1].label)
  assert(options[1].preset=='siege-line' and options[2].preset=='nests')
  assert(options[2].label=="Nests' mix: the base's own spawn by evolution",options[2].label)
  -- Walls belong to the sector of the card that saw them.
  front{cards={card(60,200,0,'G0L0F0W0'),card(61,-200,0,'G0L0F0W1')},defenses={gun(1,45),gun(2,70)}}
  assert(not composition.picture(s,3,SECTOR,100).walls,'walls of another sector reached this front')
  -- and to a current card: a card past the target window no longer counts.
  front{cards={card(60,200,0,'G0L0F0W0',30000),card(61,205,0,'G0L0F0W1',0)}}
  assert(not composition.picture(s,3,SECTOR,36001).walls,'walls of a stale card reached this front')
  -- An artillery turret covers nothing a walking unit meets.
  front{defenses={sighting(1,'artillery-turret','artillery-turret',100,0,0)}}
  assert(composition.picture(s,3,SECTOR,100).exposure==0,'vanilla artillery counts on the approach')
end
print('PASS the front picture holds only what the base witnessed on the approach')

-- Each preset's witnessed condition (5.5.2).
do
  -- Shore: water filed for the front's sector (book.water is keyed by the
  -- target sector whose approach crossed water).
  front{water={[SECTOR]={seen=40}}}
  assert(offered()=='shore,flood,nests',offered())
  front{water={[contacts.sector({x=-150,y=0})]={seen=40}}}
  assert(offered()=='flood,nests','water of another sector reached this front')
  -- Siege line: 3 or more seen turrets on the approach, or walls.
  front{defenses={gun(1,45),gun(2,70),gun(3,95)}}
  assert(offered()=='siege-line,nests',offered())
  front{defenses={gun(1,45),gun(2,70)}}
  assert(offered()=='nests',offered())
  front{walls=true}
  assert(offered()=='siege-line,flood,nests',offered())
  -- Flood: at most 1 seen turret and no recent deaths there. One death stays
  -- recent for one half-life.
  front{defenses={gun(1,45)}}
  assert(offered()=='flood,nests',offered())
  deaths.record(s,3,SECTOR,'physical',1,0)
  assert(offered(17999)=='nests','a death within the half-life is not recent')
  assert(offered(18001)=='flood,nests','a death older than the half-life is still recent')
  -- Laser shield: lasers at least half the seen turrets, or laser kills at
  -- least half the recent deaths.
  front{defenses={laser(1,45),laser(2,70),gun(3,95),gun(4,120)}}
  assert(offered()=='siege-line,laser-shield,nests',offered())
  front{defenses={laser(1,45),gun(2,70),gun(3,95)}}
  assert(offered()=='siege-line,nests',offered())
  front()
  deaths.record(s,3,SECTOR,'laser',3,0)
  deaths.record(s,3,SECTOR,'physical',2,0)
  assert(offered()=='laser-shield,nests',offered())
  front()
  deaths.record(s,3,SECTOR,'laser',2,0)
  deaths.record(s,3,SECTOR,'physical',3,0)
  assert(offered()=='nests',offered())
  -- Fire shield: the same for flamethrowers and fire.
  front{defenses={flame(1,45),flame(2,70),gun(3,95)}}
  assert(offered()=='siege-line,fire-shield,nests',offered())
  front{defenses={flame(1,45),gun(2,70),gun(3,95)}}
  assert(offered()=='siege-line,nests',offered())
  front()
  deaths.record(s,3,SECTOR,'fire',3,0)
  deaths.record(s,3,SECTOR,'physical',2,0)
  assert(offered()=='fire-shield,nests',offered())
  -- Kills count only among recent deaths.
  front()
  deaths.record(s,3,SECTOR,'fire',1,0)
  assert(offered(18001)=='flood,nests','an old fire kill offered the fire shield')
end
print('PASS each preset is offered on its witnessed condition, the nests\' mix always')

-- The menu (5.5.3): at most four options, the three best-ranked offered
-- presets plus the nests' mix, each labelled with its witnessed reason; the
-- default is the top-ranked preset, which leads.
do
  front{walls=true,defenses={laser(1,100),flame(2,150)},water={[SECTOR]={seen=40}}}
  assert(offered()=='shore,siege-line,laser-shield,fire-shield,nests',offered())
  local options,default,menu_front=composition.options(s,3,100)
  assert(ids(options)=='mix:3:shore,mix:3:siege-line,mix:3:laser-shield,mix:3:nests',ids(options))
  -- The host asks the composition question about a menu of mix options.
  dofile('qa/lua/host_contract.lua')(options,'composition menu','mix')
  assert(default=='mix:3:shore' and decisions.composition(s,3,100)=='shore')
  -- The menu's front is the sector of the base's default target. The menu
  -- and its front come from one reading of the base's targets.
  assert(menu_front==SECTOR,'the menu front is '..tostring(menu_front))
  local targets=require('campaign.wave_targets')
  local candidates,reads=targets.candidates,0
  targets.candidates=function(...) reads=reads+1 return candidates(...) end
  local preset,chosen_front=decisions.composition(s,3,100)
  targets.candidates=candidates
  assert(preset=='shore' and chosen_front==SECTOR and reads==1,
    'the composition read the targets '..reads..' times for front '..tostring(chosen_front))
  assert(options[1].label=='Shore: water seen at the east approach',options[1].label)
  assert(options[2].label=='Siege line: 1 flamethrower turret, 1 laser turret and walls seen at the east approach (turrets: few; guns: none)',options[2].label)
  assert(options[3].label=='Laser shield: lasers are 1 of 2 seen turrets at the east approach (lasers: half of them)',options[3].label)
  -- Trial evidence first: a laser shield that destroyed a target here leads.
  assert(composition.record(s,3,SECTOR,'laser-shield','success',100))
  options,default=composition.options(s,3,120)
  assert(ids(options)=='mix:3:laser-shield,mix:3:shore,mix:3:siege-line,mix:3:nests',ids(options))
  assert(default=='mix:3:laser-shield' and decisions.composition(s,3,120)=='laser-shield')
  -- Evidence of another front or another base is not this front's.
  front{walls=true,defenses={laser(1,100),flame(2,150)},water={[SECTOR]={seen=40}}}
  assert(composition.record(s,3,'nauvis/9,9','laser-shield','success',100))
  s.bases[4]={id=4,anchor={x=0,y=0},surface=1,members={},book={cards={},defenses={}}}
  assert(composition.record(s,4,SECTOR,'fire-shield','success',100))
  assert(ranked()=='shore,siege-line,laser-shield,fire-shield,nests',ranked())
  -- Labels name the rounded recent losses and the killing damage.
  front{defenses={laser(1,45),laser(2,70),gun(3,95),gun(4,120)}}
  deaths.record(s,3,SECTOR,'laser',3,0)
  deaths.record(s,3,SECTOR,'physical',2,0)
  options=composition.options(s,3,100)
  assert(options[2].label=='Laser shield: lasers are 2 of 4 seen turrets and lasers killed 3 of 5 recent losses at the east approach (lasers: half of them)',
    options[2].label)
  front()
  deaths.record(s,3,SECTOR,'fire',3,0)
  deaths.record(s,3,SECTOR,'physical',2,0)
  assert(composition.options(s,3,100)[1].label=='Fire shield: fire killed 3 of 5 recent losses at the east approach (flamethrowers: most of them)')
  front{defenses={gun(1,45)}}
  assert(composition.options(s,3,100)[1].label=='Flood: 1 gun turret seen and no recent losses at the east approach (turrets: few)')
  front()
  assert(composition.options(s,3,100)[1].label=='Flood: no turrets seen and no recent losses at the east approach (turrets: none)')
  front{cards={card(60,0,-200,'G0L0F0W1')}}
  assert(composition.options(s,3,100)[1].label=='Siege line: walls seen at the north approach (turrets: none; guns: none)')
  front{cards={card(60,-150,150,'G0L0F0W1')}}
  assert(composition.options(s,3,100)[1].label=='Siege line: walls seen at the south-west approach (turrets: none; guns: none)')
  -- Two half-lives on, half a loss is left, a quarter by lasers: the share
  -- holds, and the label names at least one loss for it.
  front()
  deaths.record(s,3,SECTOR,'laser',1,0)
  deaths.record(s,3,SECTOR,'physical',1,0)
  assert(composition.options(s,3,36000)[1].label=='Laser shield: lasers killed 1 of 1 recent losses at the east approach (lasers: half of them)',
    composition.options(s,3,36000)[1].label)
end
print('PASS at most four options with their witnessed reasons; the top-ranked preset is the default')

-- The shield that fits most of the seen turrets goes before the siege line (5.5.3); trials
-- still go first, and without a siege line the table order holds.
do
  local function order(turrets,walls) front{defenses=turrets,walls=walls} return ranked() end
  assert(order{laser(1,45),laser(2,70),gun(3,95)}=='laser-shield,siege-line,nests',ranked())
  assert(order{flame(1,45),flame(2,70),gun(3,95)}=='fire-shield,siege-line,nests',ranked())
  assert(order{laser(1,45),laser(2,70),gun(3,95),gun(4,120)}=='siege-line,laser-shield,nests','half of the turrets put the shield first: '..ranked())
  assert(order({laser(1,45)},true)=='laser-shield,siege-line,flood,nests',ranked())
  assert(order{laser(1,45)}=='flood,laser-shield,nests','the shield went before the flood: '..ranked())
  front{defenses={laser(1,45),laser(2,70),laser(3,95)},water={[SECTOR]={seen=40}}}
  assert(ranked()=='shore,laser-shield,siege-line,nests','the shield went before the shore: '..ranked())
  front{defenses={laser(1,45),laser(2,70),laser(3,95)}}
  assert(composition.record(s,3,SECTOR,'siege-line','success',100))
  assert(ranked()=='siege-line,laser-shield,nests','a trial no longer goes first: '..ranked())
end
print('PASS the shield that fits most of the seen turrets goes before the siege line')

-- The menu offers a preset only while the swarm may field one of its roles
-- now (a fair role-tier its evolution unlocks); the nests' mix always.
do
  -- Early game: no hostile force can counter any role-tier, so none is fielded.
  allowed={}
  front()
  assert(offered()=='flood,nests',offered())
  assert(ids(composition.options(s,3,100))=='mix:3:nests','Flood was offered without a fieldable swarm or runner')
  assert(decisions.composition(s,3,100)=='nests')
  allowed={['runner-1']=true}
  assert(ids(composition.options(s,3,100))=='mix:3:flood,mix:3:nests','one fieldable role did not offer Flood')
  -- A preset without a fieldable role leaves its place to the next one: the normal
  -- spitter alone serves Shore and the siege line, and both shields wait.
  front{walls=true,defenses={laser(1,100),flame(2,150)},water={[SECTOR]={seen=40}}}
  allowed={['spitter-1']=true}
  assert(ids(composition.options(s,3,100))=='mix:3:shore,mix:3:siege-line,mix:3:nests',
    ids(composition.options(s,3,100)))
  -- With tank tier 1 fair, the shields field their tanks.
  allowed={['spitter-1']=true,['tank-1']=true}
  assert(ids(composition.options(s,3,100))=='mix:3:shore,mix:3:siege-line,mix:3:laser-shield,mix:3:nests',
    ids(composition.options(s,3,100)))
  -- Without the normal spitter Shore has no fieldable role (artillery is not fair) and
  -- leaves its place to the fire shield.
  allowed={['tank-1']=true}
  assert(ids(composition.options(s,3,100))=='mix:3:siege-line,mix:3:laser-shield,mix:3:fire-shield,mix:3:nests',
    ids(composition.options(s,3,100)))
  allowed=every_role
end
print('PASS the menu offers only presets the swarm may field now, the nests\' mix always')

-- No witnessed front, no fitting preset: the nests' mix alone.
do
  front{cards={}}
  local options,default,menu_front=composition.options(s,3,100)
  assert(ids(options)=='mix:3:nests' and default=='mix:3:nests' and decisions.composition(s,3,100)=='nests')
  assert(menu_front==nil,'a base without a witnessed target has a menu front')
  front{cards={card(60,200,0,'G0L0F0W1',0)}}
  assert(ids(composition.options(s,3,36001))=='mix:3:nests','a card older than the target window made a front')
  assert(composition.picture(s,3,'nauvis/9,9',100)==nil,'a sector without a current card has a picture')
  assert(composition.picture(s,99,SECTOR,100)==nil and ids(composition.options(s,99,100))=='mix:99:nests',
    'a base outside the registry has a front')
end
print('PASS without a witnessed front only the nests\' mix is offered')

-- Rotation (5.5.5): two consecutive failures of the top preset put the
-- second-ranked one first until it fails twice or a wave succeeds.
do
  local now=1000
  local turrets={gun(1,45),gun(2,70),gun(3,95),laser(4,120),laser(5,145),laser(6,170)}
  front{walls=true,defenses=turrets}
  assert(ranked(now)=='siege-line,laser-shield,nests',ranked(now))
  assert(composition.record(s,3,SECTOR,'siege-line','failure',100))
  assert(ranked(now)=='siege-line,laser-shield,nests','one failure rotated the top preset')
  assert(composition.record(s,3,SECTOR,'siege-line','failure',200))
  assert(ranked(now)=='laser-shield,nests,siege-line',ranked(now))
  assert(composition.options(s,3,now)[1].id=='mix:3:laser-shield' and decisions.composition(s,3,now)=='laser-shield')
  assert(composition.record(s,3,SECTOR,'laser-shield','failure',300))
  assert(ranked(now)=='laser-shield,nests,siege-line','one failure ended the second preset\'s turn')
  assert(composition.record(s,3,SECTOR,'laser-shield','failure',400))
  assert(ranked(now)=='nests,siege-line,laser-shield',ranked(now))
  local options,default=composition.options(s,3,now)
  assert(ids(options)=='mix:3:nests,mix:3:siege-line,mix:3:laser-shield' and default=='mix:3:nests'
    and decisions.composition(s,3,now)=='nests','the menu after both turns: '..ids(options))
  -- A wave succeeds: the rotation ends and the evidence orders again.
  front{walls=true,defenses=turrets}
  assert(composition.record(s,3,SECTOR,'siege-line','failure',100))
  assert(composition.record(s,3,SECTOR,'siege-line','failure',200))
  assert(composition.record(s,3,SECTOR,'laser-shield','success',300))
  assert(ranked(now)=='laser-shield,siege-line,nests',ranked(now))
  assert(composition.record(s,3,SECTOR,'laser-shield','failure',400))
  assert(composition.record(s,3,SECTOR,'laser-shield','failure',500))
  assert(ranked(now)=='siege-line,nests,laser-shield','the rotation outlived a success: '..ranked(now))
end
print('PASS two failures in a row move the top preset behind the next until it fails twice or a wave succeeds')

-- The outcomes and the rotation are the composition rule of 5.5.5, not
-- learning from past experience: they hold with that setting off too.
do
  local turrets={gun(1,45),gun(2,70),gun(3,95),laser(4,120),laser(5,145),laser(6,170)}
  front{walls=true,defenses=turrets}
  settings.global['fed-experience'].value=false
  assert(composition.record(s,3,SECTOR,'siege-line','failure',100))
  assert(composition.record(s,3,SECTOR,'siege-line','failure',200))
  assert(ranked(300)=='laser-shield,nests,siege-line',ranked(300))
  assert(decisions.composition(s,3,300)=='laser-shield','the rotation stopped without past experience')
  settings.global['fed-experience'].value=true
  -- Only a known preset, a wave outcome and a registered base are recorded.
  front{walls=true,defenses=turrets}
  assert(not composition.record(s,3,SECTOR,'tank-rush','failure',100))
  assert(not composition.record(s,3,SECTOR,'siege-line','done',100))
  assert(not composition.record(s,99,SECTOR,'siege-line','failure',100))
  assert(trials.evidence(3,SECTOR,300).samples==0 and trials.evidence(99,SECTOR,300).samples==0)
end
print('PASS outcomes and the rotation hold without past experience, for known presets and bases only')
