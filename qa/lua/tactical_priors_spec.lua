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
