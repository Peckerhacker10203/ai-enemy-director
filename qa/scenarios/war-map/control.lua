-- The war map: a factory that lives, four enemy bases around it, and a player
-- by script. It measures what the enemy does to the factory, with the mod and
-- without it: nothing here knows the mod, and every arm starts from one save
-- that the base game alone has made (qa/war_runs.py).
--
-- The map seed decides the terrain, the sides, the way to the outposts and the
-- nests. The factory's smoke, the evolution and the attacks are the engine's own.
local plan=require('plan')
local player=require('player')
local measure=require('measure')
local check=require('check')
local config=require('config')

-- Far from the spawn, where no terrain is made yet when the scene sets its rules.
local ORIGIN={x=4096,y=4096}
local CHUNKS=11
local EVOLUTION=0.7
-- The smoke of the hours before: so much in a chunk of the factory, less with
-- every chunk of distance, none from the last one on.
local SMOKE,SMOKE_CHUNKS=320,9

local function at(x,y) return {x=ORIGIN.x+x,y=ORIGIN.y+y} end

local function terrain(s)
  local gen=s.map_gen_settings
  for name in pairs(gen.autoplace_controls) do
    -- The ores stay in the rules of the map: the mod reads there what the player can build.
    local size=prototypes.autoplace_control[name].category=='resource' and 1 or 0
    if name~='trees' and name~='water' then gen.autoplace_controls[name]={frequency=1,size=size,richness=1} end
  end
  gen.autoplace_controls.water={frequency=1,size=0.5}
  gen.cliff_settings.richness=0
  s.map_gen_settings=gen
  -- The enemies of the spawn's own terrain, far away, take no part.
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  s.request_to_generate_chunks(ORIGIN,CHUNKS)
  s.force_generate_chunk_requests()
  -- The only ore near the factory is what its plan lays under the drills.
  for _,e in ipairs(s.find_entities_filtered{type='resource'}) do e.destroy() end
end

-- Dry ground without trees and rocks, as under any factory.
local function level(s,x,y,reach)
  local area={at(x-reach,y-reach),at(x+reach,y+reach)}
  local tiles={}
  for _,tile in ipairs(s.find_tiles_filtered{area=area,collision_mask='water_tile'}) do
    tiles[#tiles+1]={name='grass-1',position=tile.position}
  end
  s.set_tiles(tiles)
  for _,e in ipairs(s.find_entities_filtered{area=area,type={'tree','simple-entity','cliff','fish'}}) do e.destroy() end
end

-- A player who has just reached the chemical science pack: everything below it
-- is researched, and of its own technologies those the factory is built with.
local CHEMICAL={'laser','laser-turret','construction-robotics','electric-energy-distribution-2','advanced-material-processing-2'}

local function research(force)
  local known={['automation-science-pack']=true,['logistic-science-pack']=true,['military-science-pack']=true}
  local names={}
  for name,technology in pairs(force.technologies) do
    local fits=technology.enabled
    for _,pack in ipairs(technology.research_unit_ingredients) do fits=fits and known[pack.name] end
    if fits then names[#names+1]=name end
  end
  for _,name in ipairs(CHEMICAL) do names[#names+1]=name end
  for _,name in ipairs(names) do force.technologies[name].researched=true end
end

local function build_factory(q,s)
  local force=game.forces.player
  for _,place in ipairs(q.places) do level(s,place.x,place.y,place.half+8) end
  local pond={}
  for x=plan.POND[1][1],plan.POND[2][1]-1 do
    for y=plan.POND[1][2],plan.POND[2][2]-1 do pond[#pond+1]={name='water',position=at(x,y)} end
  end
  s.set_tiles(pond)
  for _,row in ipairs(q.buildings) do
    local p=at(row.x,row.y)
    if row.line then level(s,row.x,row.y,2) end
    if row.ore then
      for dx=-2,2 do
        for dy=-2,2 do
          local tile={x=p.x+dx,y=p.y+dy}
          if row.name=='electric-mining-drill' and not s.find_entity(row.ore,tile) then
            s.create_entity{name=row.ore,position=tile,amount=100000}
          end
        end
      end
    end
    local e=assert(s.create_entity{name=row.name,position=p,force=force,recipe=row.recipe,
      direction=row.direction and defines.direction[row.direction]},'the map has no room for '..row.name)
    if row.role then
      q.roles[e.position.x..','..e.position.y]={role=row.role,ore=row.ore}
      if row.role=='stock' then q.stocks[#q.stocks+1]=e.position
      else q.chests[#q.chests+1]={at=e.position,role=row.role,ore=row.ore} end
    end
    if row.line then q.line[#q.line+1]=e.position end
    if e.electric_buffer_size then e.energy=e.electric_buffer_size end
    player.equip(s,e,row)
  end
end

local RING={{'biter-spawner',0},{'biter-spawner',60},{'spitter-spawner',120},{'biter-spawner',180},{'biter-spawner',240},
  {'spitter-spawner',300},{'medium-worm-turret',30},{'medium-worm-turret',120},{'medium-worm-turret',210},{'medium-worm-turret',300}}

local function build_nests(q,s)
  for _,nest in ipairs(q.nests) do
    for _,row in ipairs(RING) do
      local spawner=row[1]~='medium-worm-turret'
      local angle,far=math.rad(nest.turn+row[2]),spawner and 11 or 19
      local p=s.find_non_colliding_position(row[1],at(nest.x+math.cos(angle)*far,nest.y+math.sin(angle)*far),32,1)
      s.create_entity{name=row[1],position=assert(p,'no room for a nest'),force='enemy'}
    end
  end
end

local function smoke(s)
  for i=-SMOKE_CHUNKS,SMOKE_CHUNKS do
    for j=-SMOKE_CHUNKS,SMOKE_CHUNKS do
      local amount=SMOKE*(1-math.sqrt(i*i+j*j)/SMOKE_CHUNKS)
      if amount>0 then s.pollute(at(32*i,32*j),amount) end
    end
  end
end

script.on_init(function()
  local s=game.surfaces.nauvis
  local random=game.create_random_generator(plan.seed(s.map_gen_settings.seed))
  local drawn=plan.draw(random)
  local q={origin=ORIGIN,places=drawn.places,buildings=drawn.buildings,nests=drawn.nests,
    chests={},stocks={},line={},roles={},player=player.new()}
  storage.war=q
  terrain(s)
  research(game.forces.player)
  build_factory(q,s)
  build_nests(q,s)
  smoke(s)
  game.forces.enemy.set_evolution_factor(EVOLUTION,s)
  q.buildings=nil
end)

local function run() return storage.war end

script.on_nth_tick(60,function(event)
  local q,s=run(),game.surfaces.nauvis
  if not q.record then
    game.speed=config.speed
    q.record=measure.new(s,q,event.tick,config.ticks)
  end
  player.load(s)
  if event.tick%600==0 then
    player.trains(q,s)
    player.visit(q,s,event.tick)
    player.walk_line(q,s)
    measure.sample(q.record,s,event.tick)
    if event.tick-q.record.start==config.ticks then measure.finish(q.record,s) end
  end
  if config.check and check.update(q,s,event.tick) then
    log('ENEMY-DIRECTOR-PASS war-map')
    script.finish_test(true)
  end
end)

measure.listen(run,player.attacked)
