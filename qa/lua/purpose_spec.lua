local fixture=dofile('qa/lua/front_fixture.lua')
local f=fixture()
local purpose=require('field.target_purpose')
local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
local function machine(x,product)
  local e=f.entity('assembling-machine','assembling-machine-2',x,0,f.player)
  e.status=defines.entity_status.working
  e.get_recipe=function() return {products={{name=product,type='item'}}} end
  return e
end
prototypes={item={plate={},cartridge={type='ammo'},rifle={type='gun'},sentry={place_result={type='ammo-turret'}}},
  get_entity_filtered=function() return {} end}
local plain=machine(8,'plate')
local ammo=machine(12,'cartridge')
local gun=machine(14,'rifle')
local turret=machine(16,'sentry')
local power=f.entity('solar-panel','solar-panel',27,0,f.player)
local function rank(e) return purpose.observe(e,n) end
assert(rank(power)>rank(ammo),'energy supply should lead')
for _,e in ipairs{ammo,gun,turret} do
  local value,evidence=rank(e)
  assert(value>rank(plain) and evidence:find(e.get_recipe().products[1].name,1,true),'observed production output missing')
end
ammo.status=17
ammo.get_recipe=function() error('reading a stopped recipe') end
assert(rank(ammo)<rank(plain),'a stopped weapon line kept its production rank')
print('PASS supply, active weapon outputs and idle alternatives')

local survey=require('field.industry_survey')
local book={}
local phase={daytime=.5,ticks_per_day=1000}
local function visit(id,seen,daytime,state)
  phase.daytime=daytime
  local note={id=id,name='lab',position={x=id*64,y=0},force_index=1,seen=seen,
    phase=survey.phase(phase),day=phase.ticks_per_day,state=state}
  survey.deliver_shift(book,note)
end
visit(1,100,.5,'outage')
visit(1,120,.5,'outage')
visit(1,600,0,'working')
visit(2,1050,.5,'working')
assert(not survey.shift_prediction(book,phase,1080))
visit(1,1100,.5,'outage')
assert(not survey.shift_prediction(book,phase,1120),'duplicate visit in same window')
visit(2,1600,0,'working')
assert(not survey.shift_prediction(book,phase,1605),'wrong daytime')
phase.daytime=.5
local shift=assert(survey.shift_prediction(book,phase,2100))
assert(shift.id==1,'working control inherited outages')
survey.depart_shift(book,1,2100)
assert(not survey.shift_prediction(book,phase,2110),'duplicate dispatch')
visit(1,2120,.5,'working')
assert(not survey.shift_prediction(book,phase,3100),'working counterexample ignored')
visit(1,1100,.5,'outage')
assert(not survey.shift_prediction(book,phase,3100),'late report revived a disproved window')
print('PASS repeat outages, independent recovery, clock phase, control site and counterexample')
