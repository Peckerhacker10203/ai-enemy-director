-- The wave layer depends on adoption one way: loading either module from a
-- fresh module table never requires campaign.waves while wave_adoption is
-- loading, directly or through any module in between.
package.path='mod/?.lua;'..package.path
dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')

local builtin={}
for name in pairs(package.loaded) do builtin[name]=true end
local real=require

-- Loads the module with every mod module unloaded and returns each chain of
-- loading modules in which wave_adoption led to a require of campaign.waves.
local function load(root)
  for name in pairs(package.loaded) do
    if not builtin[name] then package.loaded[name]=nil end
  end
  local loading,crossings={},{}
  require=function(name)
    for _,outer in ipairs(loading) do
      if outer=='campaign.wave_adoption' and name=='campaign.waves' then
        crossings[#crossings+1]=table.concat(loading,' > ')..' > '..name
      end
    end
    if package.loaded[name]~=nil then return package.loaded[name] end
    loading[#loading+1]=name
    local module=real(name)
    loading[#loading]=nil
    return module
  end
  require(root)
  require=real
  return crossings
end

local through_adoption=load('campaign.wave_adoption')
assert(#through_adoption==0,'wave_adoption requires campaign.waves: '..table.concat(through_adoption,'; '))
local through_waves=load('campaign.waves')
assert(#through_waves==0,'wave_adoption requires campaign.waves: '..table.concat(through_waves,'; '))
assert(package.loaded['campaign.wave_adoption'],'campaign.waves no longer uses wave_adoption')
print('PASS the wave layer requires adoption one way, from either load order')
