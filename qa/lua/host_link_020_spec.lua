-- A save of 0.20 in which Mother Brain planned: the mod forgets her part of the host
-- link, and what she held is free (spec 5.9.7).
local canonical=dofile('qa/lua/canonical.lua')
local save=dofile('qa/lua/save_020.lua')
local TICK=save.tick

-- A colony job is the only mission on offer.
local tried={}
local colonies=require('campaign.colonies')
colonies.propose=function(_,n)
  return {{id='colony:'..n.unit_number..':expand:1',nest=n,kind='colony',job='expand',min_count=4,limit=8}}
end
colonies.valid=function() return true end
colonies.launch=function(v,offer) tried[#tried+1]=v.id return 'party:'..v.id,offer.recruit_limit end
require('field.intelligence').propose=function() return {} end

save.load()
local link=storage.fed_link
local kept={world=true,seq=true,pending=true,status=true,host_port=true,game_port=true,retired=true,reset_tick=true,boot_tick=true}
for _,key in ipairs(dofile('mod/field/ordered.lua').keys(link)) do assert(kept[key],'the host link kept '..key..'='..canonical(link[key])) end
assert(link.world=='w1' and link.seq==40 and link.retired=='s1' and not next(link.pending),'the link lost its world or kept a question')
assert(canonical(storage.fed_host_options)==canonical{['fed-host-port']=61344,['fed-game-port']=34199},
  'the map kept '..canonical(storage.fed_host_options))
assert(storage.enemy_director.admin_profiles==nil,'the map kept who may choose a profile')
assert(canonical(storage.fed_decision_counts)==canonical{operation={requested=3,cancelled=1}},'the counts of the plan questions stayed')
print('PASS a 0.20 save loads without the plan, the outbox and the profiles of Mother Brain')

-- Her plan held the whole bank of 9 credits for 1,501 ticks more.
local planner=require('campaign.operation_planner')
local rules={difficulty='hard',recruit_limit=8,reserve=true,model_missions=true,building_open=true}
local id,count,class=planner.launch(rules,TICK+60)
assert(id and count==8 and class=='front','the plan of the save holds credits: '..tostring(id)..', '..tostring(count)..' units')
print('PASS the credits she held are free at once')

-- The host is told nothing of a profile, a memory or pictures, and answers without them.
local sent={}
helpers.send_udp=function(_,data) sent[#sent+1]=data end
helpers.table_to_json=function(v) return v end
local session=require('inference.map_session')
game.is_multiplayer=function() return false end
game.connected_players={{index=1}}
session.tick(TICK+60,require('campaign.map_rules').get())
local hello=assert(sent[1],'no hello')
local fields={kind=true,v=true,world=true,boot=true,open=true,replyPort=true,tick=true,session=true}
for key in pairs(hello) do assert(fields[key],'the hello carries '..key) end
print('PASS the hello names no profile')
