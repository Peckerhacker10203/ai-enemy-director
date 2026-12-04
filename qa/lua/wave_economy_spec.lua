package.path='mod/?.lua;'..package.path
table_size=function(t) local size=0 for _ in pairs(t) do size=size+1 end return size end
local budget=require('campaign.wave_budget')
local rules=budget.rules{difficulty='nightmare',economy={start_credits=12,credit_cap=180,income=2,
  pollution_income=12,loss_income=8,active_limit=180,recruit_max=60,max_fronts=3}}
local poor=budget.rules{difficulty='hard',economy={start_credits=2,credit_cap=20,income=3,
  pollution_income=0,loss_income=0,active_limit=3,recruit_max=7,max_fronts=1}}
assert(budget.new(0,poor).credits==2,'new map ignored its opening balance')
assert(poor.front_limit==1 and rules.front_limit==3,'map and difficulty must both admit each front')

do
  local recovery=require("campaign.local_recovery")
  local s=budget.new(0,rules)
  local pacing={dynamic_pauses=true,recovery_ticks=1800}
  local machine={type="assembling-machine",max_health=300,position={x=0,y=0},surface={index=1}}
  assert(recovery.impact(machine,2,290)==1 and recovery.impact(machine,180,100)==2)
  assert(recovery.impact(machine,250,0)==3)
  budget.pressure(s,60,pacing,1)
  budget.pressure(s,62,pacing,1)
  assert(not s.peak_tick,"a burst of minor hits is a single event")
  budget.pressure(s,65,pacing,3)
  assert(s.peak_tick==65,"a destroyed facility must count even immediately after a scratch")
end

local enemy, pollute={},100
storage={}
game={forces={enemy=enemy}}
local registry={nests={},index={}}
local guards={}
local calls=0
local surface={name='nauvis',index=1,get_pollution=function() return pollute end,is_chunk_generated=function() return true end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end}
prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
surface.find_entities_filtered=function(query)
  assert(query.radius==20 and query.type=='unit' and query.limit<=48,'census must stay local and bounded')
  calls=calls+1
  return guards[query.position.x] or {}
end
for i=1,72 do
  local nest={valid=true,active=true,name='biter-spawner',type='unit-spawner',unit_number=i,
    position={x=i*30,y=0},force=enemy,surface=surface}
  registry.nests[i],registry.index[i]={id=i,nest=nest},i
  local bucket={}
  for j=1,7 do bucket[j]={valid=true,active=true,name='small-biter',force=enemy,unit_number=i*100+j,
    surface=surface,position={x=nest.position.x,y=1},
    commandable={spawner=nest},ai_settings={join_attacks=true}} end
  guards[nest.position.x]=bucket
end
local state=budget.new(0,rules)
local function advance(s,r,t,registry) budget.advance(s,r,t,registry) end
assert(not budget.offer(state,rules,599,0,false),'opening raids bypassed grace')
local opening=assert(budget.offer(state,rules,60,0,true))
assert(opening.defense_only and opening.recruit_limit==6)
local first=assert(budget.offer(state,rules,600,0,false))
assert(first.recruit_limit==6)
advance(state,rules,1800,registry)
assert(calls>0 and calls<=8)
assert(state.credits>12 and state.credits<30,'wealth must grow gradually')
local after=state.credits
advance(state,rules,1800,registry)
assert(state.credits==after and calls<=8,'duplicate income or census at same tick')
for tick=1815,72000,15 do
  local previous=calls
  advance(state,rules,tick,registry)
  assert(calls-previous<=8,'a game update scanned more than its local window')
end
assert(state.credits==180 and state.maturity==100,'72 full seven-animal nests cannot mature while holding reserves')

-- The two populated sources belong to separate census batches. The third
-- sample contains only empty sites, so any continued strength needs evidence.
local function small_network(overlap)
  local map={name='nauvis'}
  local sites={nests={},index={}}
  local local_guards={}
  for i=1,24 do
    local x=overlap and i==9 and 30 or i*30
    local n={valid=true,active=true,name='biter-spawner',unit_number=i,force=enemy,surface=map,position={x=x,y=0}}
    sites.nests[i],sites.index[i]={id=i,nest=n},i
    if (i==1 or i==9) and not local_guards[x] then
      local_guards[x]={}
      for j=1,7 do
        local_guards[x][j]={valid=true,active=true,name='small-biter',unit_number=100*i+j,
          force=enemy,surface=map,position={x=x,y=1},ai_settings={join_attacks=true},commandable={}}
      end
    end
  end
  map.find_entities_filtered=function(q) return local_guards[q.position.x] or {} end
  local bank=budget.new(0,rules)
  advance(bank,rules,1800,sites)
  advance(bank,rules,3600,sites)
  return bank,sites,local_guards[30]
end
assert(small_network(true).maturity==0,'overlapping samples counted the same seven animals twice')
for _,change in ipairs{'destroyed nest','dead units','deployed units','left the nest','expired'} do
  local bank,sites,units=small_network(false)
  assert(bank.maturity==3,'two independently seen native groups did not contribute eight surplus animals')
  local tick=5400
  if change=='destroyed nest' then sites.nests[1].nest.valid=false
  elseif change=='expired' then tick=36000
  else
    for _,u in ipairs(units) do
      if change=='dead units' then u.valid=false
      elseif change=='deployed units' then u.commandable.parent_group={}
      else u.position={x=3000,y=0} end
    end
  end
  advance(bank,rules,tick,sites)
  assert(bank.maturity==0,change..' still contributed maturity')
end
for i=1,3 do
  local t=72000+(i-1)*300
  local offer=assert(budget.offer(state,rules,t,i-1,false))
  assert(offer.front_gate==nil and offer.recruit_limit==60,'missing independent wallet and front room')
  assert(offer.recruit_limit==60 and budget.book(state,100+i,60,t,offer))
  assert(not budget.book(state,200+i,1,t,offer),'second front used same offer in same tick')
end
assert(state.spent==180 and state.credits==0 and budget.active_units(state)==180)
budget.release_missing(state,{[101]=60,[102]=60,[103]=59})
assert(budget.active_units(state)==179,'lost animal still consumes a slot')
budget.release_missing(state,{[101]=60,[102]=60})
assert(budget.active_units(state)==120 and state.spent==180,'closing a front refunded or retained its animals')
local lowered=assert(budget.offer(state,poor,74000,2,true),'an open recon slot no longer kept the offer')
assert(lowered.front_gate=='all_fronts_committed','lowered map limits admitted an additional front')
assert(state.credits<=20)

local constrained=budget.new(0,poor)
local dry_rules=budget.rules{difficulty='medium',economy={start_credits=2,income=0,pollution_income=0,loss_income=0}}
local dry=budget.new(0,dry_rules)
assert(budget.offer(dry,dry_rules,600,0,false).recruit_limit==2,'a frozen bank promised more than it holds')
advance(constrained,poor,1800,registry)
local available=assert(budget.offer(constrained,poor,1800,0,false))
assert(available.recruit_limit==3 and not budget.book(constrained,8,4,1800,available))
assert(budget.book(constrained,8,2,1800,available))
assert(not budget.spend_brood(constrained,500,1800,poor))
local before=constrained.credits
assert(budget.spend_brood(constrained,1,1800,poor) and constrained.credits==before-1)
assert(constrained.spent==2 and budget.active_units(constrained)==2,'unhatched brood counted as deployed')

-- One hot registered nest must contribute whichever census slot it occupies.
do
  local function peak(hot)
    local indexed={nests={},index={}}
    local map={name='nauvis',find_entities_filtered=function() return {} end,
      get_pollution=function(p) return p.x==hot and 100 or 0 end,is_chunk_generated=surface.is_chunk_generated,get_tile=surface.get_tile}
    for id=1,120 do indexed.nests[id],indexed.index[id]={nest={valid=true,active=true,name='biter-spawner',unit_number=id,
      force=enemy,surface=map,position={x=id,y=0}}},id end
    local s=budget.new(0,rules)
    for t=15,18000,15 do budget.advance(s,rules,t,indexed) end
    return s.last_income
  end
  assert(peak(1)==14 and peak(120)==14,'pollution disappeared when the census aligned with payday')
end

-- A nest that went without its death event (a script's destroy(), the map editor)
-- leaves its base when the census meets it, and a base without a nest is none.
do
  local bases=require('field.bases')
  local sites={nests={},index={}}
  for id=1,9 do
    local nest={valid=true,active=true,name='biter-spawner',unit_number=id,force=enemy,surface=surface,position={x=id<9 and id or 9000,y=0}}
    sites.nests[id],sites.index[id]={id=id,nest=nest},id
  end
  bases.migrate(sites)
  assert(table_size(sites.bases)==2)
  sites.nests[3].nest.valid,sites.nests[9].nest.valid=false,false
  local bank=budget.new(0,rules)
  budget.advance(bank,rules,120,sites)
  assert(#sites.bases[1].members==7 and not sites.nests[3].base,'a nest that is gone stays in its base')
  assert(sites.bases[2],'the census met more nests than its batch')
  budget.advance(bank,rules,240,sites)
  assert(not sites.bases[2] and sites.bases[1],'a base whose only nest is gone stands')
end

local polluted,clean=budget.new(0,rules),budget.new(0,rules)
polluted.credits,clean.credits=0,0
pollute=0;advance(clean,rules,1800,registry)
pollute=100;advance(polluted,rules,1800,registry)
assert(polluted.credits>clean.credits,'local pollution had no effect')
pollute=0
local loss=budget.new(0,rules)
local origin=registry.nests[1].nest
assert(budget.nest_lost(loss,registry,origin,100,rules),'neighbour failed to witness lost nest')
assert(not budget.nest_lost(loss,registry,origin,101,rules),'same nest loss credited twice')
local isolated=registry.nests[12].nest
isolated.position={x=9000,y=0}
assert(not budget.nest_lost(loss,registry,isolated,102,rules),'unwitnessed loss counted')
assert(loss.credits==12,'loss made an immediate cash award')
for i=2,8 do budget.nest_lost(loss,registry,registry.nests[i].nest,110+i,rules) end
local maximum,settled
for cycle=1,5 do
  loss.credits=0;advance(loss,rules,cycle*1800,nil)
  if cycle==1 then maximum=loss.credits else assert(loss.credits<=maximum) end
  settled=loss.credits
end
assert(maximum==10 and settled==2,'revenge must be bounded and return to baseline')

local legacy=budget.new(0)
legacy.booked[7]=true;legacy.credits=4;legacy.spent=5
budget.release_missing(legacy,{[7]=3})
assert(budget.active_units(legacy)==3 and legacy.credits==4 and legacy.spent==5,'old paid front charged again')

-- Run the registered map callbacks, including settings cache invalidation and
-- native death events. The missing Planet scope would be observable here.
local callbacks,initialize,api={},nil,nil
script={on_event=function(events,f)
  for _,name in ipairs(type(events)=='table' and events or {events}) do callbacks[name]=f end
end,on_init=function(f) initialize=f end,on_configuration_changed=function() end,on_nth_tick=function() end}
defines={events=setmetatable({},{__index=function(_,name) return name end})}
remote={add_interface=function(_,interface) api=interface end}
commands={add_command=function() end}
package.preload['mod-gui']=function() return {} end
settings={global={},startup={['fed-role-units']={value='on'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
settings.global['fed-wave-start'].value=15
storage={}
game.tick=0;game.connected_players={};game.is_multiplayer=function() return false end
dofile('mod/control.lua')
initialize()
assert(api.status().credits==15)
local function change(name,value)
  settings.global[name].value=value
  callbacks.on_runtime_mod_setting_changed{setting=name,tick=game.tick}
end
change('fed-wave-start',99)
assert(api.status().credits==15,'changing the template granted an unearned opening balance')
change('fed-wave-bank',13)
assert(api.status().credits==13 and api.status().credit_cap==13,'live bank cap took effect too late')
-- The bank always holds the dearest unit a clutch may begin with, 12 credits at tier 5.
change('fed-wave-bank',3)
assert(api.status().credits==12 and api.status().credit_cap==12,'the bank may be too small for a clutch of one unit')
do
  local roles,dearest=require('campaign.roles'),0
  for _,preset in ipairs(require('campaign.composition').PRESETS) do
    local most=0
    for _,share in pairs(preset.shares or {}) do most=math.max(most,share) end
    for role,share in pairs(preset.shares or {}) do
      if share==most then for tier=1,5 do dearest=math.max(dearest,roles.price(role,tier)) end end
    end
  end
  assert(dearest==12,'the dearest first unit of a clutch costs '..dearest)
end
change('fed-wave-size',10)
assert(api.status().economy.recruit_max==10 and api.status().generation==5,'stale setting or in-flight order generation')
local spawner1,spawner2=registry.nests[1].nest,registry.nests[2].nest
for _,n in ipairs{spawner1,spawner2} do callbacks.on_entity_spawned{spawner=n,tick=0} end
local function died(n) callbacks.on_entity_died{entity=n,tick=game.tick} end
game.tick=10
died(spawner1);died(spawner1)
assert(api.status().recent_nest_losses==1 and api.status().credits==12)
spawner2.surface={name='gleba',index=2}
died(spawner2)
assert(api.status().recent_nest_losses==1,'off-world event changed Nauvis funding')
print('PASS evolving wave bank, bounded local evidence, three funded fronts, real unit cap and old saves')

-- Lane B retired the siege trial (T16): no wave rule, live setting or
-- planner filter of it is left in the lane A files.
do
  assert(budget.rules{difficulty='hard',siege_trial=true}.siege_trial==nil,'the wave rules still carry the siege trial')
  for path,word in pairs{['mod/control.lua']='fed-siege-trial',['mod/campaign/operation_planner.lua']='incubate'} do
    local file=assert(io.open(path,'r'))
    local source=file:read('*a')
    file:close()
    assert(not source:find(word,1,true),path..' still holds '..word)
  end
end
print('PASS the retired siege trial leaves no rule, setting or filter behind')

-- Feints were a raid tactic and retired with the raids (spec 5.2.12): no
-- setting, panel row, map rule or wave rule of them is left.
do
  local declared={}
  data={extend=function(_,rows) for _,row in ipairs(rows) do declared[row.name]=row end end}
  dofile('mod/settings.lua')
  assert(declared['fed-difficulty'] and not declared['fed-feints'],'fed-feints is still declared')
  settings={global={['fed-feints']={value=true}},startup={}}
  for name,row in pairs(declared) do settings.global[name]={value=row.default_value} end
  storage={enemy_director={},fed_host_options={}}
  assert(require('campaign.map_rules').get().feints==nil,'the map rules read fed-feints')
  assert(budget.rules{difficulty='nightmare',feints=true}.feint==nil,'the wave rules still carry feints')
  for _,path in ipairs{'mod/control.lua','mod/interface/director_panel.lua','mod/locale/en/enemy-director.cfg'} do
    local file=assert(io.open(path,'r'))
    local source=file:read('*a')
    file:close()
    assert(not source:find('fed-feints',1,true),path..' still names fed-feints')
  end
end
print('PASS the retired feints leave no setting, panel row or rule behind')
