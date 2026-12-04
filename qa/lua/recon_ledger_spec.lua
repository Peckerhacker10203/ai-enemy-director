-- Reconnaissance has its own slots, credits and ledger, apart from fronts.
package.path='mod/?.lua;'..package.path
storage={}
local budget=require('campaign.wave_budget')
local kinds=require('campaign.mission_kinds')

for _,kind in ipairs{'scout','trail','escort','relay','search','probe'} do
  assert(kinds.is_recon(kind),kind..' is not reconnaissance')
end
for _,kind in ipairs{'defend','colony'} do
  assert(not kinds.is_recon(kind),kind..' is not a front')
end
assert(not kinds.is_recon(nil),'a party without a kind counted as reconnaissance')

local economy={start_credits=12,credit_cap=180,income=2,pollution_income=0,loss_income=0,
  active_limit=180,recruit_max=60,max_fronts=3}
local function rules(level) return budget.rules{difficulty=level,economy=economy} end
for _,v in ipairs{{'easy',1,4,1},{'medium',2,6,1},{'hard',2,8,2},{'nightmare',3,10,3}} do
  local r=rules(v[1])
  assert(r.recon_limit==v[2] and r.recon_cap==v[3] and r.front_limit==v[4],v[1]..' slots or recon cap')
end
local easy,medium,hard=rules('easy'),rules('medium'),rules('hard')

-- Credits: one per income period, capped, and never part of the main bank.
do
  local lean=budget.rules{difficulty='medium',economy={start_credits=0,credit_cap=180,income=1,pollution_income=0,loss_income=0}}
  local s=budget.new(0,lean)
  assert(s.recon_credits==0 and next(s.recon_booked)==nil,'a new director started with reconnaissance')
  for t=1800,5400,1800 do budget.advance(s,lean,t) end
  assert(s.recon_credits==3,'three income periods did not add three recon credits')
  assert(s.credits==3,'recon income reached the main bank')
  local idle=budget.new(0,lean)
  budget.advance(idle,lean,5400)
  assert(idle.recon_credits==3 and idle.credits==3,'an idle gap lost recon credits')
  for t=7200,18000,1800 do budget.advance(s,lean,t) end
  assert(s.recon_credits==6,'recon credits passed the Medium cap')
  budget.advance(s,lean,19800)
  assert(s.recon_credits==6,'recon credits kept growing at the cap')
  local low=budget.rules{difficulty='easy',economy={start_credits=0,credit_cap=180,income=1,pollution_income=0,loss_income=0}}
  budget.advance(s,low,19800)
  assert(s.recon_credits==4,'a lower difficulty kept recon credits above its cap')
end

-- On Medium a committed front leaves both recon slots open.
do
  local s=budget.new(0,medium)
  local first=assert(budget.offer(s,medium,1800,0,false,0))
  assert(first.front_gate==nil and first.free_recon==2 and first.recon_open,'open offer')
  assert(budget.book(s,1,6,1800,first))
  local offer,gate=budget.offer(s,medium,1800,1,false,0)
  assert(offer,'a committed front closed reconnaissance')
  assert(offer.free_recon==2 and offer.recon_open,'wrong slot room')
  assert(offer.front_gate=='all_fronts_committed' and gate=='all_fronts_committed','the front gate was lost')
  assert(not budget.book(s,2,1,1800,offer),'a gated front offer booked a front')
  assert(budget.offer(s,medium,1800,1,false).free_recon==2,'an omitted recon count was not read as none')
  assert(budget.offer(s,medium,1800,1,false,2)==nil,'live reconnaissance outside the ledger left a slot open')
  -- A live front outside the ledger gates fronts as well; the booking obeys the offer's gate.
  local unbooked=budget.new(0,medium)
  local held=assert(budget.offer(unbooked,medium,1800,1,false,0))
  assert(held.front_gate=='all_fronts_committed' and not budget.book(unbooked,3,1,1800,held),'a gated front was booked')
  -- Without recon room the offer ends with the front gate, as before.
  local opening=budget.new(0,medium)
  assert(budget.book(opening,1,6,600,assert(budget.offer(opening,medium,600,0,false))))
  local none,reason=budget.offer(opening,medium,600,1,false)
  assert(none==nil and reason=='all_fronts_committed','a front gate without recon credits kept the offer')
end

-- Reconnaissance does not pace raids, and neither the main bank nor the unit
-- limit gates it.
do
  local s=budget.new(0,hard)
  local offer=assert(budget.offer(s,hard,1800,0,false,0))
  local wave,operations,spent=s.next_wave,s.operations,s.spent
  assert(budget.book_recon(s,20,1,offer),'reconnaissance was not booked')
  assert(s.next_wave==wave and s.operations==operations and s.spent==spent,'reconnaissance counted as a raid')
  assert(s.recon_credits==0 and s.credits==12 and s.recon_booked[20]==1 and next(s.booked)==nil)
  assert(budget.active_units(s)==0,'a scout counted toward the unit limit')
  local raid=assert(budget.offer(s,hard,1800,0,false,1))
  assert(raid.front_gate==nil,'reconnaissance delayed the front')
  assert(budget.book(s,21,6,1800,raid))
  local paced,cooldown=budget.offer(s,hard,1800,1,false,1)
  assert(paced==nil and cooldown=='wave_cooldown','a raid no longer paced the next raid')

  local broke=budget.new(0,medium)
  budget.advance(broke,medium,1800)
  broke.credits=0
  local open,gate=budget.offer(broke,medium,1800,0,false,0)
  assert(open and gate=='no_credits' and open.front_gate=='no_credits','an empty bank closed reconnaissance')
  assert(open.recon_open and open.recruit_limit==0)

  -- A lowered unit limit leaves more animals committed than it admits.
  local tight=budget.rules{difficulty='hard',economy={start_credits=12,credit_cap=180,income=2,pollution_income=0,
    loss_income=0,active_limit=4,recruit_max=60,max_fronts=3}}
  local full=budget.new(0,hard)
  assert(budget.book(full,1,6,1800,assert(budget.offer(full,hard,1800,0,false,0))))
  local crowded=assert(budget.offer(full,tight,2100,1,false,0),'the unit limit closed reconnaissance')
  assert(crowded.front_gate=='animal_limit' and crowded.recon_open,'the unit limit gated reconnaissance')
  assert(crowded.recruit_limit==0,'a crowded offer carried negative room')
end

-- An escorted mission pays its scout in recon credits and its escort from the bank.
do
  local s=budget.new(0,hard)
  budget.advance(s,hard,9000)
  local offer=assert(budget.offer(s,hard,9000,0,false,0))
  assert(s.recon_credits==5 and s.credits==12,'five periods on Hard')
  assert(budget.book_recon(s,30,1,offer,4),'the escorted mission was not booked')
  assert(s.recon_credits==4 and s.credits==8 and s.recon_booked[30]==5,'escort charges')
  assert(not budget.book_recon(s,30,1,offer),'one party was booked twice')
  assert(not budget.book_recon(s,31,1,offer,9),'escorts exceeded the bank')
  assert(not budget.book_recon(s,31,5,offer),'scouts exceeded the recon credits')
  for _,bad in ipairs{{0,0},{1.5,0},{1,-1},{1,0.5},{'1',0}} do
    assert(not budget.book_recon(s,31,bad[1],offer,bad[2]),'an invalid party size was booked')
  end
  assert(not budget.book_recon(s,31,1,nil),'reconnaissance was booked without an offer')
  assert(not budget.book(s,30,1,9000,offer),'reconnaissance was booked again as a front')
  assert(budget.book(s,40,6,9000,offer),'an open front was refused')
  assert(not budget.book_recon(s,40,1,offer),'a front was booked again as reconnaissance')
  assert(budget.book_recon(s,31,1,offer))
  assert(not budget.book_recon(s,32,1,offer),'reconnaissance passed the Hard slot limit')
  assert(s.recon_credits==3 and s.credits==2,'a refused booking charged credits')
end

-- Live reconnaissance outside the ledger fills slots for booking as well.
do
  local s=budget.new(0,medium)
  budget.advance(s,medium,5400)
  assert(budget.book_recon(s,90,1,assert(budget.offer(s,medium,5400,0,false,0))))
  local offer=assert(budget.offer(s,medium,5400,0,false,2),'open fronts lost the offer')
  assert(offer.front_gate==nil and offer.free_recon==0 and not offer.recon_open,'live reconnaissance left a slot open')
  assert(not budget.book_recon(s,91,1,offer,1),'a scout was booked past the live recon limit')
  assert(s.recon_credits==2 and s.credits==12 and s.recon_booked[91]==nil,'a refused booking charged credits')
end

-- A lower limit holds new reconnaissance back until the load is under it.
do
  local s=budget.new(0,medium)
  budget.advance(s,medium,5400)
  local offer=assert(budget.offer(s,medium,5400,0,false,0))
  assert(budget.book_recon(s,61,1,offer) and budget.book_recon(s,62,1,offer))
  assert(budget.book(s,60,6,5400,offer))
  local closed,gate=budget.offer(s,easy,5400,1,false,2)
  assert(closed==nil and gate=='all_fronts_committed','Easy offered a second recon slot')
  budget.release_missing(s,{},{[61]=1,[62]=1})
  assert(next(s.booked)==nil and s.recon_booked[61]==1 and s.recon_booked[62]==1,'the finished front was not released')
  local fronts=assert(budget.offer(s,easy,5700,0,false,2))
  assert(fronts.front_gate==nil and fronts.free_recon==0 and not fronts.recon_open,'Easy reopened reconnaissance under load')
  assert(not budget.book_recon(s,63,1,fronts),'Easy booked past its recon limit')
  budget.release_missing(s,{},{[62]=1})
  assert(s.recon_booked[61]==nil and not budget.offer(s,easy,5700,0,false,1).recon_open,'one party is still the Easy limit')
  budget.release_missing(s,{},{})
  local free=assert(budget.offer(s,easy,5700,0,false,0))
  assert(free.free_recon==1 and free.recon_open,'released reconnaissance kept its slot')
  assert(budget.book_recon(s,71,1,free,2) and budget.book(s,70,4,5700,free))
  budget.release_missing(s,{},{})
  assert(next(s.booked)==nil and next(s.recon_booked)==nil,'release_missing kept a finished party')
end

-- Each booking follows its party into the ledger of its live class.
do
  local s=budget.new(0,medium)
  s.booked[80]=1
  s.recon_booked[81]=5
  budget.release_missing(s,{},{[80]=1,[81]=3})
  assert(s.booked[80]==nil and s.recon_booked[80]==1,'a scout booked as a front did not move to the recon ledger')
  assert(s.recon_booked[81]==3,'a recon booking ignored its surviving party')
  budget.release_missing(s,{})
  assert(next(s.recon_booked)==nil,'reconnaissance outlived its party')
end

-- Saves from before the ledger gain it empty; a current ledger is kept.
do
  local legacy={credits=4,booked={[7]=3},income_tick=0}
  budget.migrate(legacy)
  assert(legacy.recon_credits==0 and next(legacy.recon_booked)==nil and legacy.booked[7]==3,'legacy save')
  legacy.recon_credits,legacy.recon_booked[9]=2,1
  budget.migrate(legacy)
  assert(legacy.recon_credits==2 and legacy.recon_booked[9]==1,'migration reset a current ledger')
end

-- The game update runs without a host, splits live parties by kind, decides once per
-- cycle (phase 2), and plans reference fronts only when they are open.
do
  local nth,initialize,configure={},nil,nil
  script={active_mods={base='2.1.25'},on_event=function() end,on_init=function(f) initialize=f end,
    on_configuration_changed=function(f) configure=f end,on_nth_tick=function(n,f) nth[n]=f end}
  defines={events=setmetatable({},{__index=function(_,name) return name end})}
  remote={add_interface=function() end}
  commands={add_command=function() end}
  package.preload['mod-gui']=function() return {} end
  settings={global={}}
  data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
  dofile('mod/settings.lua')
  table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
  storage={}
  game={tick=0,forces={enemy={}},surfaces={},connected_players={},is_multiplayer=function() return false end}
  local updates,fronts_planned,offered=0,0,nil
  local returning={}
  package.loaded['field.missions']={update=function() updates=updates+1 return returning end,
    suspend=function() end,attacker=function() end,migrate=function() end}
  -- The scouts hatch at a living local nest, so an empty stock reserves the clutch price (R64, R72).
  game.forces.enemy.get_evolution_factor=function() return 0 end
  local nursery={valid=true,active=true,unit_number=9,name='biter-spawner',surface={name='nauvis'},force=game.forces.enemy}
  package.loaded['campaign.operation_planner']={try_operation=function() fronts_planned=fronts_planned+1 end,
    launch=function(offer) offered=offer end,scout_nursery=function() return nursery end}
  dofile('mod/control.lua')
  initialize()
  local state=storage.fed_director
  assert(state.recon_credits==0 and next(state.recon_booked)==nil,'a new map started without the recon ledger')
  state.recon_credits,state.recon_booked=nil,nil
  configure()
  assert(state.recon_credits==0 and next(state.recon_booked)==nil,'an old save did not gain the recon ledger')

  nth[15]{tick=15}
  assert(updates==1 and offered==nil,'a director without a host did not update, or decided outside its phase')
  state.recon_booked[5]=1
  nth[15]{tick=30}
  assert(updates==2,'booked reconnaissance stopped updating without a host')
  assert(next(state.recon_booked)==nil,'reconnaissance outlived its party')

  local function party(id,kind)
    local group={valid=true,members={}}
    local unit={valid=true,unit_number=id,commandable={parent_group=group}}
    group.members[1]=unit
    return {spec={kind=kind},group=group,recruits={[id]=true}}
  end
  local trips=require('field.engagements').state()
  -- Every mission is reconnaissance (spec 5.2.12); a colony job is a front.
  trips.missions={[5]=party(5,'scout')}
  returning={[5]=true}
  local colonies=require('campaign.colonies')
  local colony_update=colonies.update
  local job=party(6,'colony')
  job.members=job.recruits
  storage.fed_colonies={missions={[6]=job}}
  colonies.update=function() return {[6]=true} end
  -- A scout booked as a front before the ledger split moves to the recon ledger.
  state.booked[5],state.booked[6]=1,1
  -- The empty scout stock reserves the clutch price (ruling R64); one credit lies above it.
  state.recon_credits=2
  nth[15]{tick=1830}
  assert(state.booked[6]==1 and state.booked[5]==nil and state.recon_booked[5]==1,'live parties were not split by kind')
  assert(offered and offered.front_gate=='all_fronts_committed' and offered.free_recon==1,'the live recon count missed the offer')
  assert(offered.recon_reserve==2,'control did not pass the clutch reserve to the offer')
  trips.missions[7],returning[7]=party(7,'trail'),true
  nth[15]{tick=1890}
  assert(offered==nil,'an unbooked live scout left a recon slot open')

  returning={}
  colonies.update=colony_update
  storage.fed_colonies=nil
  settings.global['fed-reference-mode'].value=true
  state.next_wave=1000000
  nth[15]{tick=1890}
  assert(fronts_planned==0,'reference play planned a front through a recon slot')
  state.next_wave=0
  nth[15]{tick=1950}
  assert(fronts_planned==1,'reference play stopped planning open fronts')
end
print('PASS recon slots and credits, ungated reconnaissance, escort charges, lower limits, ledger reconciliation and the live split')
