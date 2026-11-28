package.path='mod/?.lua;'..package.path
local respite=require('campaign.local_recovery')
local s={}
local obj={type='mining-drill',position={x=31,y=10},surface={index=1}}
local next_door={type='radar',position={x=33,y=10},surface=obj.surface}
assert(respite.open(s,next_door,90))
respite.loss(s,obj,100,180)
assert(not respite.open(s,next_door,200),'recovery crossed a chunk edge')
assert(respite.open(s,{position={x=200,y=0},surface=obj.surface},200))
assert(respite.open(s,{position=next_door.position,surface={index=2}},200))
assert(respite.open(s,next_door,281))
print('PASS local repair window, expiry and surface isolation')
