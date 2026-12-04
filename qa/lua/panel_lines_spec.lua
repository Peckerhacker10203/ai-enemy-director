-- The admin panel's recon and wave lines (spec 5.9.6) and the support report's
-- wave, question and work counts (spec 5.2.2, 5.2.13). Only engine services are
-- simulated; the director status the panel and the report read is stubbed.
local gui=dofile('qa/lua/gui_fixture.lua')

local snapshot={enabled=true,reference=false,brain='off',difficulty='medium',recruitment='free-units',surface_scope='nauvis'}
settings={global={}}
for _,key in ipairs{'fed-map-enabled','fed-map-recruitment','fed-map-surface','fed-map-admin-profiles','fed-difficulty',
    'fed-native-map-pacing','fed-dynamic-pauses','fed-experience','fed-brain-profile','fed-brain-images','fed-reference-mode'} do
  settings.global[key]={value=false}
end
package.preload['mod-gui']=function() return {get_button_flow=function() return gui(nil,{}) end,button_style='button'} end
package.loaded['campaign.map_rules']={get=function() return snapshot end,can_select_profile=function() return true end,
  advertised_profile=function() return true end}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
defines={entity_status={working=1},group_state={moving=1,attacking_distraction=2,attacking_target=3}}

local director_status
remote={call=function(name,method)
  assert(name=='factorio-enemy-director' and method=='status','the panel read something else than the director status')
  return director_status
end}
script={active_mods={base='2.1.25',director='0.30.0'},mod_name='director'}

local player={index=1,valid=true,admin=true,force={index=1},gui={screen=gui(nil,{})}}
game={tick=600,is_multiplayer=function() return false end,get_player=function() return player end,
  connected_players={player}}
storage={fed_link={game_port=34197,profiles={},pending={},status='ready',roles={tactic='ready',operation='ready',brain='off'}},
  fed_director={credits=40,booked={},recon_booked={},scent={}}}

local budget=require('campaign.wave_budget')
local panel_ui=require('interface.director_panel')
local report=require('interface.support_report')
local minimum=assert(budget.rules(snapshot).scout_minimum,'the wave rules carry no scout minimum')

-- The locale text of a caption, as the engine would draw it.
local locale={}
do
  local section
  for line in io.lines('mod/locale/en/campaign-panel.cfg') do
    local name=line:match('^%[(.-)%]$')
    if name then section=name
    else
      local key,text=line:match('^([%w_%-]+)=(.*)$')
      if key then locale[section..'.'..key]=text end
    end
  end
end
local function render(caption)
  local text=assert(locale[caption[1]],'no locale text for '..tostring(caption[1]))
  return (text:gsub('__(%d+)__',function(n) return tostring(caption[tonumber(n)+1]) end):gsub('\\n','\n'))
end

local function copy(value)
  if type(value)~='table' then return value end
  local result={}
  for key,child in pairs(value) do result[key]=copy(child) end
  return result
end
local function same(a,b)
  if type(a)~='table' or type(b)~='table' then return a==b end
  for key,value in pairs(a) do if not same(value,b[key]) then return false end end
  for key in pairs(b) do if a[key]==nil then return false end end
  return true
end

-- Two living scouts and one queued scout egg: the scouts the minimum is
-- compared with. The other stocked unit and the scout of a dead nest are none.
prototypes={entity={},mod_data={['fed-roles']={data={units={['fed-scout-biter-1']={role='scout'},['fed-tank-biter-1']={role='tank'}}}}}}
local function stocked(name,home) return {unit={valid=true,name=name},home={valid=home}} end
storage.fed_brood={stock={stocked('fed-scout-biter-1',true),stocked('fed-scout-biter-1',true),stocked('fed-tank-biter-1',true),
  stocked('fed-scout-biter-1',false)},stock_size=4,scout_jobs={a={remaining=1}},assault_jobs={}}
director_status={status='ready',active_recon=2,
  funnel={recon_returned=5,recon_lost=1,trail_end_budget=4,trail_end_blocked=2,trail_end_water=3,trail_end_hit=9},
  waves={commanded=7,holding=2,engaged=3,breaches=1,released={small=2,migrated=3,['stale-twice']=1},cycle={}}}

-- Admins see both lines, worded as the spec has them.
local before=copy(storage)
panel_ui.open(player,'ready')
local panel=assert(player.gui.screen.enemy_director_panel)
local recon=assert(panel.fed_recon_status,'no recon line')
local waves=assert(panel.fed_waves_status,'no wave line')
assert(recon.visible and waves.visible,'admins do not see the recon and wave lines')
assert(render(recon.caption)==string.format(
  'Recon: 2 out, 5 home, 1 lost · scouts 3 of minimum %d · trails ended: budget 4, blocked 2, water 3',minimum),
  'recon line: '..render(recon.caption))
assert(render(waves.caption)=='Waves: 7 commanded, 2 holding, 3 engaged, 1 at a breach · released 6',
  'wave line: '..render(waves.caption))
assert(same(storage,before),'drawing the lines changed simulation state')

-- The campaign line no longer shows the research, the active specialization or the manoeuvre.
local campaign=assert(panel.fed_campaign_status,'no campaign line')
assert(campaign.caption[1]=='fed-campaign.status' and #campaign.caption==5,
  'the campaign line still carries research, specialization or manoeuvre')
assert(render(campaign.caption)==string.format('Wave credits 40/%d · Committed animals 0 · Incubating 1',campaign.caption[3]),
  'campaign line: '..render(campaign.caption))
for _,key in ipairs{'none','runner','armored','siege'} do
  assert(locale['fed-campaign.'..key]==nil,'the panel locale still names '..key)
end
assert(not locale['fed-campaign.status']:find('Research',1,true) and not locale['fed-campaign.status']:find('Manoeuvre',1,true))

-- The line reads the status the wave layer gives.
do
  local records={}
  for i,phase in ipairs{'holding','holding','dispatched','breach','staging'} do
    local state=phase=='dispatched' and defines.group_state.attacking_target or defines.group_state.moving
    records[i]={id=i,phase=phase,group={valid=true,state=state}}
  end
  storage.fed_waves={records=records,released={small=2,stale=1}}
  director_status.waves=require('campaign.waves').status()
  panel_ui.sync(player,'ready')
  assert(render(panel.fed_waves_status.caption)=='Waves: 5 commanded, 2 holding, 1 engaged, 1 at a breach · released 3',
    'wave line of the wave layer: '..render(panel.fed_waves_status.caption))
  storage.fed_waves=nil
end

-- The release reasons are open-ended keys: whatever they are, they sum.
director_status.waves.released={a=1,b=2,['0.20-migrated']=4,[ 'brand new reason' ]=8}
panel_ui.sync(player,'ready')
assert(render(panel.fed_waves_status.caption):find('released 15$'),'released reasons were not summed')

-- A status without the new fields and no brood (a world before the wiring) reads as zeros.
director_status={status='ready'}
storage.fed_brood=nil
panel_ui.sync(player,'ready')
assert(render(panel.fed_recon_status.caption)==string.format(
  'Recon: 0 out, 0 home, 0 lost · scouts 0 of minimum %d · trails ended: budget 0, blocked 0, water 0',minimum))
assert(render(panel.fed_waves_status.caption)=='Waves: 0 commanded, 0 holding, 0 engaged, 0 at a breach · released 0')

-- A player who is no admin sees neither line.
director_status={status='ready',active_recon=2,waves={commanded=1,holding=0,engaged=0,breaches=0,released={}}}
player.admin=false
panel_ui.sync(player,'ready')
assert(not panel.fed_recon_status.visible and not panel.fed_waves_status.visible,'a non-admin sees the recon or wave line')
player.admin=true
panel_ui.sync(player,'ready')
assert(panel.fed_recon_status.visible and panel.fed_waves_status.visible)
snapshot.enabled=false
panel_ui.sync(player,'ready')
assert(not panel.fed_recon_status.visible and not panel.fed_waves_status.visible,'the lines show on a disabled map')
snapshot.enabled=true
-- A panel kept in a save from before these lines is built again with them.
panel.fed_waves_status.destroy()
panel_ui.sync(player,'ready')
panel=assert(player.gui.screen.enemy_director_panel)
assert(panel.fed_recon_status and panel.fed_waves_status and panel.fed_waves_status.visible,'an old panel kept no wave line')
print('PASS admins see the recon and wave lines, others see neither, and the campaign line lost its retired readers')

-- The support report copies the waves, the questions and the work for admins only.
local exported
helpers={table_to_json=function(value) exported=value return '{}' end,write_file=function() end}
director_status={status='ready',difficulty='medium',
  waves={commanded=7,holding=2,engaged=3,breaches=1,released={small=2},cycle={}},
  questions={asked={wave=10,mix=4,plan=2,breach=0},answered={wave=6,mix=3,plan=1,breach=0},
    late={wave=1,mix=0,plan=0,breach=0},defaulted={wave=4,mix=1,plan=1,breach=0},
    latency={operation={p50=900,p95=2400},tactic={p50=700,p95=1500}}},
  work={nests_observed=12,waves_polled=30,breach_entries=2,follow_steps=5},
  funnel={recon_launched=9,raids_launched=14,raids_ended=13,
    by_kind={raids_launched={defend=3,front=11},raids_ended={defend=3,front=10},recon_launched={scout=9}}}}
local viewer={index=1,admin=false,print=function() end}
report.export(viewer)
assert(exported.waves==nil and exported.questions==nil and exported.work==nil,'a non-admin report carries wave, question or work counts')
viewer.admin=true
report.export(viewer)
assert(same(exported.waves,director_status.waves),'the report lost the wave counts')
assert(same(exported.work,director_status.work),'the report lost the work counts')
local questions=assert(exported.questions,'the report lost the question counts')
for _,field in ipairs{'asked','answered','late','defaulted','latency'} do
  assert(same(questions[field],director_status.questions[field]),'the question counts lost '..field)
end
assert(questions.model_decided_share==10/(10+6),'the model-decided share is not answered over answered and defaulted: '
  ..tostring(questions.model_decided_share))
-- The same from the status the question layer gives.
do
  local session=require('inference.map_session')
  for field,n in pairs{asked=4,answered=3,late=2,defaulted=1} do
    for _=1,n do session.tally('wave',field) end
  end
  storage.fed_decision_counts.operation={round_trip_ticks={60,120}}
  director_status.questions=require('campaign.wave_decisions').status()
  report.export(viewer)
  local q=exported.questions
  assert(q.asked.wave==4 and q.answered.wave==3 and q.late.wave==2 and q.defaulted.wave==1 and q.asked.mix==0,
    'the report does not read the counts of the question layer')
  assert(q.latency.operation.p50==1000 and q.latency.operation.p95==2000 and q.model_decided_share==.75,
    'the report does not read the latency and the share of the question layer')
  storage.fed_decision_counts=nil
end
director_status.questions={asked={},answered={},late={},defaulted={},latency={}}
report.export(viewer)
assert(exported.questions.model_decided_share==nil,'a share was reported with no decision made')
director_status.questions=nil
director_status.work=nil
director_status.waves=nil
report.export(viewer)
assert(exported.questions==nil and exported.work==nil and exported.waves==nil,'absent counts were invented')
print('PASS the support report copies waves, questions with the model-decided share, and work for admins only')

-- Retired names and stages: the funnel shows the live stages only, and the planner window is named for what it is.
director_status.funnel={recon_launched=9,raids_launched=14,raids_ended=13,
  by_kind={raids_launched={defend=3,front=11},raids_ended={defend=3,front=10},recon_launched={scout=9}}}
director_status.raid_reviews={{start_tick=1,scans=2}}
report.export(viewer)
local funnel=exported.funnel
assert(funnel.raids_launched==nil and funnel.raids_ended==nil and funnel.by_kind.raids_launched==nil
  and funnel.by_kind.raids_ended==nil,'the report keeps the retired raid totals')
assert(funnel.defenses_launched==3 and funnel.defenses_ended==3,'the report lost the live defense stages')
assert(funnel.recon_launched==9 and funnel.by_kind.recon_launched.scout==9,'the report lost the other stages')
assert(exported.raid_reviews==nil and same(exported.planner_reviews,director_status.raid_reviews),
  'the planner window keeps its raid name')
director_status.funnel={recon_launched=9,raids_launched=2,raids_ended=1,by_kind={}}
report.export(viewer)
assert(exported.funnel.defenses_launched==0 and exported.funnel.defenses_ended==0,'a world without defenses reports some')
assert(exported.schema_version==3,'the report changed its shape without a new schema version')
print('PASS the report shows the live funnel stages under their own names')
