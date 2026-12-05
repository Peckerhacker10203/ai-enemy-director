-- The role units the data stage builds from the role table (design 5.3.3,
-- 5.3.6, 5.4, 5.9.7), on the 2.0.77 and the 2.1.25 vanilla data.
local roles=require("campaign.roles")
local fixture=dofile("qa/lua/data_fixture.lua")

local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function near(actual,expected,what)
  assert(type(actual)=="number" and math.abs(actual-expected)<1e-9,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function equal(a,b,what)
  if type(a)~="table" or type(b)~="table" then same(a,b,what) return end
  for key,value in pairs(a) do equal(value,b[key],what.."."..tostring(key)) end
  for key in pairs(b) do assert(a[key]~=nil,what.."."..tostring(key).." missing") end
end
local function joined(list) return table.concat(list,",") end
local function color(hex,alpha)
  return {r=tonumber(hex:sub(2,3),16)/255,g=tonumber(hex:sub(4,5),16)/255,b=tonumber(hex:sub(6,7),16)/255,a=alpha}
end
local function alpha(tint) return tint.a or tint[4] or 1 end
-- CIELAB (D65) of an sRGB color with channels from 0 to 1.
local function lab(c)
  local function linear(v) return v<=0.04045 and v/12.92 or ((v+0.055)/1.055)^2.4 end
  local function f(t) return t>(6/29)^3 and t^(1/3) or t/(3*(6/29)^2)+4/29 end
  local r,g,b=linear(c.r),linear(c.g),linear(c.b)
  local x=f((0.4124564*r+0.3575761*g+0.1804375*b)/0.95047)
  local y=f(0.2126729*r+0.7151522*g+0.0721750*b)
  local z=f((0.0193339*r+0.1191920*g+0.9503041*b)/1.08883)
  return 116*y-16,500*(x-y),200*(y-z)
end
-- Icons: a role has one icon color at every tier, with its accent's hue and
-- as much of the accent's chroma as sRGB allows, at a lightness of at least
-- ICON_FLOOR that follows the accents' lightness order. qa/role_palette.py
-- checks that icons sharing a picture stay apart.
local ICON_FLOOR=70
local function accent(role) return color(roles.row(role,5).tint2,1) end
local function readable_icon(tint,role,icons,what)
  same(tint.a,1,what.." opacity")
  local l,a,b=lab(tint)
  local _,a0,b0=lab(accent(role))
  assert(l>=ICON_FLOOR-1e-9,what.." lightness "..l.." below "..ICON_FLOOR)
  -- The accent's hue: the chroma vector only shrinks.
  assert(math.abs(a*b0-b*a0)<1e-6 and a*a0+b*b0>=0,what.." changes the accent's hue")
  -- As much chroma as sRGB allows: all of it, or a channel at its limit.
  local edge=math.min(tint.r,tint.g,tint.b)<1e-6 or math.max(tint.r,tint.g,tint.b)>1-1e-6
  assert(edge or math.abs(math.sqrt(a*a+b*b)-math.sqrt(a0*a0+b0*b0))<1e-6,what.." loses chroma inside the gamut")
  if icons[role] then equal(tint,icons[role],what.." differs from the role's other icons") else icons[role]=tint end
end

-- The bite's damage: the sum of every damage effect in the ammo type.
local function bite(node)
  if type(node)~="table" then return 0 end
  if node.type=="damage" and node.damage then return node.damage.amount end
  local total=0
  for _,child in pairs(node) do total=total+bite(child) end
  return total
end
-- The two mask layers of an animation: the tint layer and the overlay layer.
local function masks(animation)
  local tint,overlay
  for _,layer in ipairs(animation.layers) do
    if layer.tint and not layer.draw_as_shadow then
      if layer.tint_as_overlay then overlay=layer else tint=layer end
    end
  end
  return assert(tint,"no tint mask"),assert(overlay,"no overlay mask")
end
local function looks(got,anchor,row,factor,what)
  local mask,edge=masks(got)
  local old_mask,old_edge=masks(anchor)
  equal(mask.tint,color(row.tint1,alpha(old_mask.tint)),what.." tint1")
  equal(edge.tint,color(row.tint2,alpha(old_edge.tint)),what.." tint2")
  for index,layer in ipairs(got.layers) do
    local old=anchor.layers[index]
    near(layer.scale,old.scale*factor,what.." layer "..index.." scale")
    near(layer.shift[1],old.shift[1]*factor,what.." layer "..index.." shift x")
    near(layer.shift[2],old.shift[2]*factor,what.." layer "..index.." shift y")
  end
end
-- A bounding box, given with numbered or named keys, as its two corners.
local function corners(box)
  local a,b=box.left_top or box[1],box.right_bottom or box[2]
  return {a.x or a[1],a.y or a[2]},{b.x or b[1],b.y or b[2]}
end
-- The box is the anchor's times the visual scale; a box the anchor leaves
-- out (the engine then uses the collision box) stays out.
local function boxed(got,anchor,factor,what)
  if not anchor then same(got,nil,what) return end
  local got_corners,old_corners={corners(got)},{corners(anchor)}
  for corner=1,2 do
    for axis=1,2 do
      near(got_corners[corner][axis],old_corners[corner][axis]*factor,what.." corner "..corner.." axis "..axis)
    end
  end
end
-- The Strong/Weak lines and the range line of a generated description.
local function lines(description)
  local found={}
  for index=2,#description do
    local part=description[index]
    if type(part)=="table" and type(part[1])=="string" and part[1]:find("^fed%-role%.") then
      local kind=part[1]:sub(#"fed-role."+1)
      if kind=="range" then
        found.range=part[2]
      else
        local types={}
        for _,piece in ipairs(part[2]) do
          if type(piece)=="table" then types[#types+1]=piece[1]:match("^damage%-type%-name%.(.+)$") end
        end
        found[kind]=joined(types)
      end
    end
  end
  return found
end

local RETIRED={"fed-reserve-spitter","fed-siege-spitter","fed-siege-ii-spitter","fed-runner-biter",
  "fed-armored-biter","fed-scout-biter"}
local VANILLA={"small-biter","medium-biter","big-biter","behemoth-biter",
  "small-spitter","medium-spitter","big-spitter","behemoth-spitter"}
-- Vanilla slot sizes per engine (design 3.2): 2.0 reads 1 everywhere.
local SLOTS={["2.0"]={1,1,1,1},["2.1"]={1,1,2,3}}

for _,engine in ipairs{"2.0","2.1"} do
  local raw=fixture(engine).raw
  -- Another mod may give a box named keys.
  if engine=="2.0" then
    local box=raw.unit["big-biter"].selection_box
    raw.unit["big-biter"].selection_box={left_top={x=box[1][1],y=box[1][2]},right_bottom={x=box[2][1],y=box[2][2]}}
  end
  local pristine=table.deepcopy(raw)
  dofile("mod/data.lua")
  dofile("mod/data-final-fixes.lua")
  local catalog=assert(raw["mod-data"] and raw["mod-data"]["fed-roles"],engine.." fed-roles").data.units

  local built,corpses,icons=0,0,{}
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local row,name,anchor_name=roles.row(role,tier),roles.name(role,tier),roles.anchor(role,tier)
      local what=engine.." "..tostring(name)
      if row and name~=anchor_name then
        built=built+1
        local u,anchor=assert(raw.unit[name],what.." is not built"),pristine.unit[anchor_name]
        local base_role,base_tier=roles.of(anchor_name)
        local factor=row.scale/roles.row(base_role,base_tier).scale
        same(u.type,"unit",what.." type")
        near(u.max_health,row.hp,what.." health")
        near(u.movement_speed,row.speed,what.." speed")
        near(u.vision_distance,row.vision,what.." vision")
        assert(u.vision_distance<50,what.." vision (R8)")
        assert(u.healing_per_tick<=anchor.healing_per_tick,what.." regenerates above its tier (R7)")
        local p=u.attack_parameters
        near(p.cooldown,row.cooldown,what.." cooldown")
        near(p.range,row.range,what.." range")
        if roles.chassis(role)=="spitter" then
          near(p.damage_modifier,row.damage,what.." damage_modifier")
          near(p.min_attack_distance,row.min_range,what.." min_attack_distance")
          equal(p.ammo_type,anchor.attack_parameters.ammo_type,what.." acid stream")
          for index,entry in ipairs(p.projectile_creation_parameters) do
            local old=anchor.attack_parameters.projectile_creation_parameters[index]
            near(entry[1],old[1],what.." spit orientation")
            near(entry[2][1],old[2][1]*factor,what.." spit x")
            near(entry[2][2],old[2][2]*factor,what.." spit y")
          end
        elseif row.damage==0 then
          same(p.ammo_type.action,nil,what.." bite has no action and deals no damage")
        else
          near(bite(p.ammo_type),row.damage,what.." bite")
        end
        -- Resistances: exactly the table's, as decrease and percent.
        local count=0
        for _,entry in ipairs(u.resistances) do
          local want=assert(row.resist[entry.type],what.." resists "..entry.type.." beyond the table")
          near(entry.decrease or 0,want.flat,what.." "..entry.type.." decrease")
          near(entry.percent or 0,want.percent,what.." "..entry.type.." percent")
          count=count+1
        end
        for _ in pairs(row.resist) do count=count-1 end
        same(count,0,what.." resistance count")
        -- A scout never joins a native attack, at every tier.
        if row.cost then
          near(u.absorptions_to_join_attack.pollution,row.cost,what.." pollution to join an attack")
          same(u.ai_settings.join_attacks,nil,what.." joins attacks")
        else
          same(role,"scout",what.." has no attack cost")
          assert(u.absorptions_to_join_attack.pollution>=1e9,what.." absorption must be unreachable")
          same(u.ai_settings.join_attacks,false,what.." may join a native attack")
        end
        -- R1: AI settings and steering come from the anchor; slots follow 5.3.3.
        for key,value in pairs(anchor.ai_settings) do
          if key~="size_in_group" then same(u.ai_settings[key],value,what.." ai_settings."..key) end
        end
        local slots=SLOTS[engine][math.min(tier,4)]*(roles.FACTOR[role] or 1)
        near(u.ai_settings.size_in_group or 1,slots,what.." size_in_group")
        assert(u.ai_settings~=anchor.ai_settings and u.ai_settings~=raw.unit[anchor_name].ai_settings,
          what.." shares the anchor's ai_settings")
        equal(u.steering,anchor.steering,what.." steering")
        same(u.steering==nil,engine=="2.0",what.." steering per engine")
        -- Look: both masks tinted, the visual scale applied to every sprite.
        looks(u.run_animation,anchor.run_animation,row,factor,what.." run")
        looks(p.animation,anchor.attack_parameters.animation,row,factor,what.." attack")
        near(u.water_reflection.pictures.scale,anchor.water_reflection.pictures.scale*factor,what.." reflection")
        -- The selection and sticker boxes follow the drawn size; the
        -- collision box stays the anchor's, so the unit paths like its tier.
        boxed(u.selection_box,anchor.selection_box,factor,what.." selection box")
        boxed(u.sticker_box,anchor.sticker_box,factor,what.." sticker box")
        equal(u.collision_box,anchor.collision_box,what.." collision box")
        same(u.factoriopedia_simulation,nil,what.." factoriopedia simulation")
        same(u.icon,nil,what.." plain icon")
        same(#u.icons,1,what.." icon layers")
        same(u.icons[1].icon,anchor.icon,what.." icon picture")
        same(u.icons[1].icon_size,64,what.." icon size")
        readable_icon(u.icons[1].tint,role,icons,what.." icon")
        -- Its own tinted corpse.
        local corpse=assert(raw.corpse[u.corpse],what.." corpse")
        corpses=corpses+1
        same(u.corpse,name.."-corpse",what.." corpse name")
        local old=pristine.corpse[anchor.corpse]
        looks(corpse.animation,old.animation,row,factor,what.." corpse")
        looks(corpse.decay_animation,old.decay_animation,row,factor,what.." corpse decay")
        near(corpse.ground_patch.sheet.scale,old.ground_patch.sheet.scale*factor,what.." blood puddle")
        equal(corpse.icons,{{icon=old.icon,icon_size=64,tint=u.icons[1].tint}},what.." corpse icon")
        -- Name and description from the same table.
        local family=name:gsub("%-%d$","")
        equal(u.localised_name,{"entity-name."..family,{"fed-tier."..tier}},what.." name")
        equal(corpse.localised_name,{"entity-name.fed-role-corpse",u.localised_name},what.." corpse name")
        local found=lines(u.localised_description)
        same(u.localised_description[2][1],"fed-role-summary."..role,what.." summary line")
        same(found.strong,#roles.strong(role,tier)>0 and joined(roles.strong(role,tier)) or nil,what.." Strong line")
        same(found.weak,#roles.weak(role,tier)>0 and joined(roles.weak(role,tier)) or nil,what.." Weak line")
        same(found.range,roles.chassis(role)=="spitter" and tostring(row.range) or nil,what.." range line")
        equal(u.factoriopedia_description,u.localised_description,what.." factoriopedia description")
      end
      -- fed-roles: every role unit, fed-spitter-5 and the vanilla units.
      if row then
        local entry=assert(catalog[name],what.." missing in fed-roles")
        same(entry.role,role,what.." role")
        same(entry.tier,tier,what.." tier")
        same(entry.chassis,roles.chassis(role),what.." chassis")
        near(entry.slots,SLOTS[engine][math.min(tier,4)]*(roles.FACTOR[role] or 1),what.." slots")
        same(entry.price,roles.price(role,tier),what.." price")
        same(entry.evolution,roles.UNLOCK[tier],what.." evolution")
        same(entry.nightmare,tier==5,what.." nightmare")
        near(entry.range,row.range,what.." range")
        equal(entry.strong,roles.strong(role,tier),what.." strong")
        equal(entry.weak,roles.weak(role,tier),what.." weak")
      end
    end
  end
  same(built,36,engine.." role units built")
  for first,icon in pairs(icons) do
    for second,other in pairs(icons) do
      if lab(accent(first))<lab(accent(second)) then
        assert(lab(icon)<=lab(other)+1e-9,engine.." "..first.." icons are lighter than "..second.." icons")
      end
    end
  end
  same(corpses,36,engine.." role corpses built")
  local listed=0
  for _ in pairs(catalog) do listed=listed+1 end
  same(listed,44,engine.." fed-roles entries (preflight F14)")
  -- The vanilla units, their corpses and the spawners' units stay vanilla.
  for _,name in ipairs(VANILLA) do
    equal(raw.unit[name],pristine.unit[name],engine.." vanilla "..name)
    equal(raw.corpse[name.."-corpse"],pristine.corpse[name.."-corpse"],engine.." vanilla "..name.." corpse")
  end
  for _,name in ipairs(RETIRED) do same(raw.unit[name],nil,engine.." retired "..name) end
  near(catalog["fed-tank-biter-4"].slots,engine=="2.0" and 1.5 or 4.5,engine.." tank tier 4 slots")
  near(catalog["fed-swarm-biter-3"].slots,engine=="2.0" and 0.5 or 1,engine.." swarm tier 3 slots")
  same(catalog["fed-spitter-5"].nightmare,true,engine.." fed-spitter-5 is a Nightmare unit")
  data,settings,mods,table.deepcopy=nil,nil,nil,nil
end
print("PASS role prototypes on 2.0 and 2.1")

-- A mod that loads earlier may leave a vanilla unit several corpses, of which the
-- role units copy the first, or none. Without a vanilla unit there is no role unit.
do
  local raw=fixture("2.1").raw
  local second=table.deepcopy(raw.corpse["big-biter-corpse"])
  second.name,second.dying_speed="another-corpse",9
  raw.corpse["another-corpse"]=second
  raw.unit["big-biter"].corpse={"big-biter-corpse","another-corpse"}
  raw.unit["small-biter"].corpse=nil
  dofile("mod/data.lua")
  same(raw.unit["fed-tank-biter-3"].corpse,"fed-tank-biter-3-corpse","the corpse of a unit with two")
  same(raw.corpse["fed-tank-biter-3-corpse"].dying_speed,raw.corpse["big-biter-corpse"].dying_speed,"the first of them")
  same(raw.unit["fed-tank-biter-1"].corpse,nil,"a role unit whose anchor has no corpse")
  same(raw.corpse["fed-tank-biter-1-corpse"],nil,"its corpse")
  assert(raw.corpse["fed-tank-biter-2-corpse"],"the other corpses")
  raw=fixture("2.1").raw
  raw.unit["behemoth-biter"]=nil
  local ok,message=pcall(dofile,"mod/data.lua")
  assert(not ok and message:find("no vanilla behemoth%-biter"),"a missing vanilla unit was not reported")
  data,settings,mods,table.deepcopy=nil,nil,nil,nil
end
print("PASS a vanilla unit with several corpses or none")

-- 0.30.0 migration (design 5.9.7): exactly the six renames.
do
  local file=assert(io.open("mod/migrations/0.30.0.json","rb"))
  local text=file:read("*a")
  file:close()
  assert(text:match('^%s*{%s*"entity"%s*:%s*%['),"the migration renames entities only")
  local renames,count={},0
  for old,new in text:gmatch('%[%s*"([^"]+)"%s*,%s*"([^"]+)"%s*%]') do
    assert(not renames[old],"renamed twice: "..old)
    renames[old],count=new,count+1
  end
  same(count,6,"renames")
  local WANT={["fed-scout-biter"]="fed-scout-biter-1",["fed-runner-biter"]="fed-runner-biter-3",
    ["fed-armored-biter"]="fed-tank-biter-3",["fed-siege-spitter"]="fed-artillery-spitter-3",
    ["fed-siege-ii-spitter"]="fed-artillery-spitter-4",["fed-reserve-spitter"]="medium-spitter"}
  for old,new in pairs(WANT) do same(renames[old],new,"rename of "..old) end
  same(roles.row("artillery",3).range,20,"the siege spitter keeps its range 20 as artillery tier 3")
end
print("PASS 0.30.0 migration")

-- Locale: one name per role family with the tier word, the summaries and the
-- line templates; the 0.20 brood names are gone.
do
  local function sections(path)
    local result,section={},nil
    for line in io.lines(path) do
      line=line:gsub("\r$","")
      local header=line:match("^%[(.+)%]$")
      if header then
        section=header
        result[section]=result[section] or {}
      elseif line:find("=") then
        local key,value=line:match("^([^=]+)=(.*)$")
        result[section][key]=value
      end
    end
    return result
  end
  local locale=sections("mod/locale/en/roles.cfg")
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name=roles.name(role,tier)
      if name and name~=roles.anchor(role,tier) then
        local family=name:gsub("%-%d$","")
        local text=assert(locale["entity-name"][family],"no name for "..family)
        assert(text:find("^__1__ %l"),family.." name starts with the tier word")
        assert(locale["fed-role-summary"][role],"no summary for "..role)
      end
    end
  end
  for tier,word in ipairs{"Small","Medium","Big","Behemoth","Nightmare"} do same(locale["fed-tier"][tostring(tier)],word,"tier word "..tier) end
  same(locale["entity-name"]["fed-mirror-biter"],"__1__ laser-resistant biter","laser-resistant name")
  same(locale["entity-name"]["fed-ceramic-biter"],"__1__ fire-resistant biter","fire-resistant name")
  assert(locale["entity-name"]["fed-role-corpse"]:find("__1__"),"corpse name")
  for _,key in ipairs{"strong","weak","range"} do assert(locale["fed-role"][key]:find("__1__"),"fed-role."..key) end
  assert(locale["fed-role"].strong:find("Strong to:"),"Strong line")
  assert(locale["fed-role"].weak:find("Weak to:"),"Weak line")
  same(io.open("mod/locale/en/brood.cfg"),nil,"brood.cfg is retired")
  same(io.open("mod/locale/en/brood-compat.cfg"),nil,"brood-compat.cfg is retired")
  same(io.open("mod/campaign/brood_final.lua"),nil,"brood_final.lua is retired")
end
print("PASS role locale")

-- Ruling T12-M3: the runtime reads role data only from the fed-roles
-- mod-data. Nothing control.lua requires, directly or through other
-- modules, may load the role table or the generator, whether the require
-- names it with dots, with slashes, through the mod's own __name__ prefix or
-- relative to the requiring file.
do
  local info=assert(io.open("mod/info.json","rb"))
  local mod=assert(info:read("*a"):match('"name"%s*:%s*"([^"]+)"'),"no mod name in info.json")
  info:close()
  local prefix="^__"..mod:gsub("%p","%%%0").."__[./]"
  -- The modules a require in module may load, in dotted form: the name from
  -- the mod root, and the same name next to the requiring file.
  local function loads(module,required)
    local name=required:gsub(prefix,""):gsub("/",".")
    local folder=module:match("^(.+)%.[^.]+$")
    return folder and {name,folder.."."..name} or {name}
  end
  local DATA_ONLY={["campaign.roles"]=true,["campaign.role_prototypes"]=true}
  -- The first require of a data-only module reachable from control (nil
  -- when there is none) and every module reached; read returns a module's
  -- source or nil.
  local function data_read(read)
    local seen,queue={},{"control"}
    while #queue>0 do
      local module=table.remove(queue)
      if not seen[module] then
        seen[module]=true
        local text=read(module)
        for required in (text or ""):gmatch('require%s*%(?%s*["\']([^"\']+)["\']') do
          for _,name in ipairs(loads(module,required)) do
            if DATA_ONLY[name] then return "mod/"..module:gsub("%.","/")..".lua requires "..required,seen end
            queue[#queue+1]=name
          end
        end
      end
    end
    return nil,seen
  end
  local found,seen=data_read(function(module)
    local file=io.open("mod/"..module:gsub("%.","/")..".lua","rb")
    if not file then return nil end
    local text=file:read("*a")
    file:close()
    return text
  end)
  assert(not found,tostring(found).." at runtime")
  assert(seen["campaign.brood"],"the runtime require graph was not followed")
  local own="__"..mod.."__"
  for _,graph in ipairs{
    {control='local r=require("campaign/roles")'},
    {control='require "'..own..'/campaign/role_prototypes"'},
    {control='require("'..own..'.campaign.roles")'},
    {control='require("'..own..'/campaign/brood")',["campaign.brood"]='require("campaign.roles")'},
    {control='require("campaign.brood")',["campaign.brood"]='require("roles")'},
    {control='require("campaign.brood")',["campaign.brood"]='local generator=require "role_prototypes"'},
  } do
    assert(data_read(function(module) return graph[module] end),
      "the guard misses "..(graph["campaign.brood"] or graph.control))
  end
end
print("PASS runtime reads roles only from fed-roles")
