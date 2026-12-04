-- Colony jobs leave the last front to the defense (spec 5.9.3): on Hard and above an
-- attack on a nest is answered while the colonies build, with the real colonies, the
-- real planner and the real ledger. Reconnaissance, clutches and fights are left out.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')
intel.propose=function() return {} end
function table_size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end

-- Plays 36,360 ticks with polluted nests that stand far apart. Every 3,000 ticks one is
-- hit; a defense fights for 600 ticks. Returns how many attacks were answered before
-- their alarm had passed, how many jobs started and the most that were out at once.
local function play(difficulty,count,economy)
  local f=fixture()
  f.enemy.get_evolution_factor=function() return 0 end
  f.map.get_pollution=function() return 50 end
  f.map.can_place_entity=function() return true end
  game.map_settings.enemy_expansion={enabled=true,max_expansion_distance=7,min_expansion_cooldown=14400}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  economy=economy or {}
  economy.start_credits,economy.credit_cap,economy.recruit_max=40,40,30
  local options={brain='off',difficulty=difficulty,experience=false,economy=economy}
  local rules=budget.rules(options)
  rules.model_missions=true
  local state=budget.new(0,rules)
  storage.fed_director=state
  local nests={}
  for i=1,count do
    local n=f.entity('unit-spawner','biter-spawner',200*i,0,f.enemy)
    n.health=350
    combat.on_spawned{spawner=n}
    for _=1,12 do f.guard(n,'small-biter') end
    nests[i]=n
  end
  local s=combat.state()
  local answered,attacks,jobs,most=0,0,0,0
  local fighting={}
  for tick=630,36990,60 do
    game.tick=tick
    state.credits=40
    for _,n in ipairs(nests) do colonies.sample(n,tick) end
    for _,g in ipairs(colonies.active_groups()) do
      if g.command.destination then for _,u in ipairs(g.members) do u.position=g.command.destination end end
    end
    local live=colonies.update(tick,rules)
    most=math.max(most,table_size(live))
    for id,until_tick in pairs(fighting) do
      if tick>=until_tick then
        s.operations[id].group.destroy()
        s.operations[id],fighting[id]=nil,nil
      else live[id]=true end
    end
    for id in pairs(live) do live[id]=1 end
    budget.release_missing(state,live,{})
    if attacks<12 and (tick-630)%3000==2940 then
      local n=nests[attacks%count+1]
      attacks=attacks+1
      combat.on_damage{entity=n,cause=f.entity('character','character',n.position.x+8,0,f.player),final_damage_amount=5,tick=tick}
    end
    local offer,gate=budget.offer(state,rules,tick,table_size(live),combat.has_alarm(tick),0)
    local id,size,class=planner.launch(offer,tick,options,gate)
    if id then
      assert(class=='front' and budget.book(state,id,size,tick,offer),'a party the ledger refuses left')
      if s.operations[id] then
        fighting[id]=tick+600
        answered=answered+1
      else jobs=jobs+1 end
    end
  end
  return attacks,answered,jobs,most
end

for _,case in ipairs{{'hard',2,1},{'hard',4,1},{'nightmare',4,2}} do
  local difficulty,count,share=table.unpack(case)
  local attacks,answered,jobs,most=play(difficulty,count)
  local label=string.format('%s with %d nests: ',difficulty,count)
  assert(attacks==12 and answered==attacks,label..answered..' of '..attacks..' attacks on a nest were answered')
  assert(jobs>=6 and most==share,label..jobs..' colony jobs started, at most '..most..' at once')
end
print('PASS an attack is answered while the colonies build')

-- With one front in all there is none to share.
do
  local attacks,answered,jobs=play('hard',2,{max_fronts=1})
  assert(answered==attacks and jobs==0,'the only front: '..answered..' answered, '..jobs..' jobs')
end
print('PASS the only front of a map is kept for the defense')
