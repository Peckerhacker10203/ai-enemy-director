package.path='mod/?.lua;'..package.path
local contacts=require('field.contact_map')
local orders=require('field.squad_orders')
local battle=require('field.battle')
local text=contacts.brief('G2L0F1W1T2Pabc')
assert(text:find('MG/laser/flame/wall 2/0/1/1',1,true) and text:find('2/3',1,true))
assert(not text:find('abc',1,true))
local opts={}
for _,phase in ipairs{'worm_guard','probe_retreat','worm_counter','fire_wait','retreat','evacuate','defend'} do
  opts[#opts+1]={id=phase,phase=phase}
end
local old={};for _,v in ipairs(opts) do old[v.id]=true end
old.fire_wait=nil
local visible=orders.model_menu(opts,'probe_retreat',old)
local seen={};for _,v in ipairs(visible) do seen[v.id]=true end
assert(#visible==6 and seen.probe_retreat and seen.defend and seen.evacuate and seen.fire_wait and seen.retreat and not seen.worm_guard)
assert(battle.outcome({kind='defend',cost=5,hits=1,damage=2,deaths=0},'timeout')=='partial')
assert(battle.outcome({kind='defend',cost=5,hits=1,damage=2,deaths=0,lethal_hit=true},'finished')=='success')
print('PASS bounded tactical priorities, readable evidence, partial objectives')

-- A common paid witness can connect a prior heavy hit and the finisher, or
-- two nearby casualties. Two distant fights must never create that report.
local losses=require('field.loss_observations')
local journal={}
local function hit(id,tick,x,kind,amount,dead,witness)
  return losses.observe(journal,witness or 9,id,{x=x,y=0},tick,kind,amount,100,dead)
end
hit(1,10,0,'explosion',60,false)
local mixed,cluster=hit(1,15,1,'physical',4,true)
assert(mixed and not cluster)
mixed,cluster=hit(2,25,4,'physical',60,true)
assert(not mixed and cluster)
assert(not select(2,hit(3,26,18,'fire',100,true)))
assert(not select(2,hit(4,27,18,'fire',100,true,11)))
assert(select(2,hit(6,28,4,'physical',100,true)),'interleaved losses hid a nearby pair')
hit(5,30,0,'explosion',90,false)
assert(not hit(5,200,0,'physical',1,true))
for id=10,30 do hit(id,200+id,0,'laser',80,false) end
assert(#journal.hits<=8)
