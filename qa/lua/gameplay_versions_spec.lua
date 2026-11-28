-- Wube added the minimum expansion distance setting in 2.1.
for _,version in ipairs{"2.0.77","2.1.7","2.1.25"} do
  script={active_mods={base=version}}
  package.loaded["campaign.colonies"]=nil
  local colonies=require("campaign.colonies")
  local enemy={}
  local nest={valid=true,active=true,unit_number=1,name="biter-spawner",surface={name="nauvis"},force=enemy,position={x=0,y=0}}
  local expansion={enabled=true,max_expansion_distance=7}
  if version~="2.0.77" then expansion.min_expansion_distance=2
  else setmetatable(expansion,{__index=function(_,key)
    assert(key~="min_expansion_distance","2.0 has no minimum expansion distance setting")
  end}) end
  game={forces={enemy=enemy},map_settings={enemy_expansion=expansion}}
  storage={}
  local site=require("campaign.colony_sites").get(nest)
  site.clearings={{p={x=40,y=0},seen=10},{p={x=75,y=0},seen=10}}
  local jobs=colonies.propose({},nest,15,{difficulty="hard",recruit_limit=4})
  local target
  for _,job in ipairs(jobs) do if job.job=="settle" then target=job.destination end end
  assert(target and target.x==(version=="2.0.77" and 40 or 75))
end
