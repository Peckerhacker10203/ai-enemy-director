package.path='mod/?.lua;'..package.path
local contacts=require('field.contact_map')
local orders=require('field.squad_orders')
local battle=require('field.battle')
local text=contacts.brief('G2L0F1W1T2Pabc')
assert(text:find('MG/laser/flame/wall 2/0/1/1',1,true) and text:find('2/3',1,true))
assert(not text:find('abc',1,true))
local opts={}
for _,phase in ipairs{'detour','feint','other_wall','intercept','supply_arm','breach','evacuate','objective'} do
  opts[#opts+1]={id=phase,phase=phase}
end
local old={};for _,v in ipairs(opts) do old[v.id]=true end
old.supply_arm=nil
local visible=orders.model_menu(opts,'feint',old)
local seen={};for _,v in ipairs(visible) do seen[v.id]=true end
assert(#visible<=6 and seen.feint and seen.objective and seen.evacuate and seen.supply_arm and seen.breach)
assert(battle.outcome({kind='objective',cost=5,hits=1,damage=2,deaths=0},'timeout')=='partial')
assert(battle.outcome({kind='objective',cost=5,hits=1,damage=2,deaths=0,lethal_hit=true},'finished')=='success')
print('PASS bounded tactical priorities, readable evidence, partial objectives')
