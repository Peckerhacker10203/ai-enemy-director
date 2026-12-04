-- Data stage only. Builds the role units from the role table (design 5.3.6,
-- 5.4): each unit is a deep copy of its vanilla anchor, so ai_settings,
-- steering (2.1), sounds, effects and animations stay the anchor's, and the
-- table sets stats, mask tints, visual scale, name and description. A unit
-- that is its own anchor (the vanilla biters and spitters) is left alone.
local roles=require("campaign.roles")
local generator={}

-- A scout's pollution to join an attack: no spawner absorbs this much, so no
-- native attack ever takes a scout.
local UNREACHABLE=1e9

local function color(hex,alpha)
  return {r=tonumber(hex:sub(2,3),16)/255,g=tonumber(hex:sub(4,5),16)/255,b=tonumber(hex:sub(6,7),16)/255,a=alpha}
end
local function opacity(tint) return tint.a or tint[4] or 1 end

-- Calls visit once for every sprite (a table naming its image) below node.
local function sprites(node,visit,seen)
  if type(node)~="table" or seen[node] then return end
  seen[node]=true
  if node.filename or node.filenames then visit(node) end
  for _,child in pairs(node) do sprites(child,visit,seen) end
end

-- The mask layers take the role's colors; the overlay mask takes tint2. Each
-- keeps the anchor's opacity, so the blend reads like vanilla.
local function paint(animation,row)
  sprites(animation,function(sprite)
    if sprite.tint and not sprite.draw_as_shadow then
      sprite.tint=color(sprite.tint_as_overlay and row.tint2 or row.tint1,opacity(sprite.tint))
    end
  end,{})
end

local function scaled(shift,factor)
  if shift.x then return {x=shift.x*factor,y=shift.y*factor} end
  return {shift[1]*factor,shift[2]*factor}
end
-- util.sprite_load multiplies a sprite's shift by the unit scale, so the
-- visual scale changes both the sprite scale and its shift. One call takes
-- all graphics of a prototype, so a sprite they share is resized once.
local function resize(nodes,factor)
  local seen={}
  for _,node in ipairs(nodes) do
    sprites(node,function(sprite)
      sprite.scale=(sprite.scale or 1)*factor
      if sprite.shift then sprite.shift=scaled(sprite.shift,factor) end
    end,seen)
  end
end

-- A bounding box with numbered or named keys, times the visual scale.
local function box(area,factor)
  if area.left_top then
    return {left_top=scaled(area.left_top,factor),right_bottom=scaled(area.right_bottom,factor),orientation=area.orientation}
  end
  return {scaled(area[1],factor),scaled(area[2],factor),area[3]}
end

-- sRGB under D65: linear light, CIE XYZ and CIELAB, both ways. The way back
-- inverts the same matrix, so a color survives the round trip.
local TO_XYZ={{0.4124564,0.3575761,0.1804375},{0.2126729,0.7151522,0.0721750},{0.0193339,0.1191920,0.9503041}}
local WHITE={0.95047,1,1.08883}
local function inverse(m)
  local cofactor={}
  for row=1,3 do
    cofactor[row]={}
    local r1,r2=row%3+1,(row+1)%3+1
    for column=1,3 do
      local c1,c2=column%3+1,(column+1)%3+1
      cofactor[row][column]=m[r1][c1]*m[r2][c2]-m[r1][c2]*m[r2][c1]
    end
  end
  local determinant=m[1][1]*cofactor[1][1]+m[1][2]*cofactor[1][2]+m[1][3]*cofactor[1][3]
  local result={}
  for row=1,3 do
    result[row]={}
    for column=1,3 do result[row][column]=cofactor[column][row]/determinant end
  end
  return result
end
local TO_RGB=inverse(TO_XYZ)
local function apply(m,x,y,z)
  return m[1][1]*x+m[1][2]*y+m[1][3]*z,m[2][1]*x+m[2][2]*y+m[2][3]*z,m[3][1]*x+m[3][2]*y+m[3][3]*z
end
local function linear(c) return c<=0.04045 and c/12.92 or ((c+0.055)/1.055)^2.4 end
local function encoded(c) return c<=0.0031308 and 12.92*c or 1.055*c^(1/2.4)-0.055 end
local function lab_curve(t) return t>(6/29)^3 and t^(1/3) or t/(3*(6/29)^2)+4/29 end
local function inverse_lab_curve(t) return t>6/29 and t^3 or 3*(6/29)^2*(t-4/29) end
local function lab(c)
  local x,y,z=apply(TO_XYZ,linear(c.r),linear(c.g),linear(c.b))
  x,y,z=lab_curve(x/WHITE[1]),lab_curve(y/WHITE[2]),lab_curve(z/WHITE[3])
  return 116*y-16,500*(x-y),200*(y-z)
end
-- Linear sRGB channels of a CIELAB color; outside 0..1 when out of gamut.
local function from_lab(l,a,b)
  local y=(l+16)/116
  return apply(TO_RGB,inverse_lab_curve(y+a/500)*WHITE[1],inverse_lab_curve(y)*WHITE[2],
    inverse_lab_curve(y-b/200)*WHITE[3])
end

-- Icons. An icon tint multiplies the whole picture, not a mask, and the roles
-- of one tier share the vanilla picture, so the tint alone tells the roles
-- apart. A role has one icon color at every tier: the hue and chroma of its
-- accent (the chroma only as far as sRGB allows) at its own lightness, which
-- keeps the accents' lightness order, spread linearly from ICON_FLOOR for the
-- darkest accent to ICON_TOP for the lightest. At L* 70 the darkest icon keeps
-- about 41 % of the vanilla icon's brightness; at 84 the lightest stays clear
-- of the untinted vanilla icon. qa/role_palette.py checks that icons sharing
-- a picture stay at least dE00 10 apart.
local ICON_FLOOR,ICON_TOP=70,84
local darkest,lightest=math.huge,-math.huge
for _,role in ipairs(roles.ROLES) do
  local five=roles.row(role,5)
  if five then
    local l=lab(color(five.tint2,1))
    darkest,lightest=math.min(darkest,l),math.max(lightest,l)
  end
end
local function icon_tint(role)
  local l,a,b=lab(color(roles.row(role,5).tint2,1))
  local lightness=ICON_FLOOR+(ICON_TOP-ICON_FLOOR)*(l-darkest)/(lightest-darkest)
  local function fits(share)
    local r,g,bl=from_lab(lightness,a*share,b*share)
    return math.min(r,g,bl)>=0 and math.max(r,g,bl)<=1
  end
  local share=1
  if not fits(share) then
    local low,high=0,1
    for _=1,40 do
      local middle=(low+high)/2
      if fits(middle) then low=middle else high=middle end
    end
    share=low
  end
  local r,g,bl=from_lab(lightness,a*share,b*share)
  return {r=encoded(r),g=encoded(g),b=encoded(bl),a=1}
end

local function tint_icons(prototype,role)
  if prototype.icons then
    for _,layer in ipairs(prototype.icons) do layer.tint=icon_tint(role) end
  elseif prototype.icon then
    prototype.icons={{icon=prototype.icon,icon_size=prototype.icon_size or 64,tint=icon_tint(role)}}
    prototype.icon,prototype.icon_size=nil,nil
  end
end

-- The damage effects of a bite, in a fixed order.
local function damages(node,found)
  if type(node)~="table" then return found end
  if node.type=="damage" and node.damage then found[#found+1]=node.damage return found end
  for _,key in ipairs{"action","action_delivery","target_effects"} do damages(node[key],found) end
  for _,child in ipairs(node) do damages(child,found) end
  return found
end

-- Melee: the bite deals the table's damage, shared out like the anchor's
-- effects; a zero-damage bite has no action at all. Spitters: the acid
-- stream stays the anchor's and the table sets its damage_modifier.
local function attack(parameters,role,row)
  parameters.cooldown=row.cooldown
  parameters.range=row.range
  if roles.chassis(role)=="spitter" then
    parameters.damage_modifier=row.damage
    parameters.min_attack_distance=row.min_range
  elseif row.damage==0 then
    parameters.ammo_type={target_type="entity"}
  else
    local effects=damages(parameters.ammo_type,{})
    local total=0
    for _,damage in ipairs(effects) do total=total+damage.amount end
    assert(total>0,"the anchor's bite deals no damage")
    for _,damage in ipairs(effects) do damage.amount=damage.amount*row.damage/total end
  end
end

local function resistances(resist)
  local kinds={}
  for kind in pairs(resist) do kinds[#kinds+1]=kind end
  table.sort(kinds)
  local list={}
  for index,kind in ipairs(kinds) do
    list[index]={type=kind,decrease=resist[kind].flat,percent=resist[kind].percent}
  end
  return list
end

local function damage_list(types)
  local list={""}
  for index,kind in ipairs(types) do
    if index>1 then list[#list+1]=", " end
    list[#list+1]={"damage-type-name."..kind}
  end
  return list
end

-- The role summary, then "Strong to" and "Weak to" when the unit has such
-- types, then the attack range for ranged roles.
local function description(role,tier,row)
  local text={"",{"fed-role-summary."..role}}
  local strong,weak=roles.strong(role,tier),roles.weak(role,tier)
  if #strong>0 then text[#text+1]="\n" text[#text+1]={"fed-role.strong",damage_list(strong)} end
  if #weak>0 then text[#text+1]="\n" text[#text+1]={"fed-role.weak",damage_list(weak)} end
  if roles.chassis(role)=="spitter" then text[#text+1]="\n" text[#text+1]={"fed-role.range",tostring(row.range)} end
  return text
end

-- A copy of the anchor's corpse, of the first where it names several; nil without
-- one.
local function corpse(raw,anchor,unit,role,row,factor)
  local name=type(anchor.corpse)=="table" and anchor.corpse[1] or anchor.corpse
  if not raw.corpse[name] then return end
  local copy=table.deepcopy(raw.corpse[name])
  copy.name=unit.name.."-corpse"
  copy.localised_name={"entity-name.fed-role-corpse",unit.localised_name}
  paint(copy.animation,row)
  paint(copy.decay_animation,row)
  resize({copy.animation,copy.decay_animation,copy.ground_patch},factor)
  tint_icons(copy,role)
  return copy
end

local function build(raw,role,tier,index)
  local row,name,anchor_name=roles.row(role,tier),roles.name(role,tier),roles.anchor(role,tier)
  local anchor=assert(raw.unit[anchor_name],"no vanilla "..anchor_name)
  local base_role,base_tier=roles.of(anchor_name)
  local factor=row.scale/roles.row(base_role,base_tier).scale
  local unit=table.deepcopy(anchor)
  unit.name=name
  unit.localised_name={"entity-name."..name:gsub("%-%d$",""),{"fed-tier."..tier}}
  unit.localised_description=description(role,tier,row)
  unit.factoriopedia_description=unit.localised_description
  unit.factoriopedia_simulation=nil
  unit.order=string.format("b-c-%02d-%d",index,tier)
  unit.max_health=row.hp
  unit.movement_speed=row.speed
  unit.vision_distance=row.vision
  unit.resistances=resistances(row.resist)
  unit.absorptions_to_join_attack={pollution=row.cost or UNREACHABLE}
  unit.ai_settings=unit.ai_settings or {}
  -- A unit without an attack cost is a scout: no native attack group may
  -- take it, not even as an idle unit.
  if not row.cost then unit.ai_settings.join_attacks=false end
  local slots=roles.FACTOR[role]
  if slots then unit.ai_settings.size_in_group=(unit.ai_settings.size_in_group or 1)*slots end
  attack(unit.attack_parameters,role,row)
  paint(unit.run_animation,row)
  paint(unit.attack_parameters.animation,row)
  resize({unit.run_animation,unit.attack_parameters.animation},factor)
  if unit.water_reflection and unit.water_reflection.pictures then
    unit.water_reflection.pictures.scale=(unit.water_reflection.pictures.scale or 1)*factor
  end
  for _,entry in ipairs(unit.attack_parameters.projectile_creation_parameters or {}) do
    entry[2]=scaled(entry[2],factor)
  end
  -- The selection and sticker boxes follow the drawn size. The collision box
  -- stays the anchor's, so the unit paths like its tier; without a sticker
  -- box the engine uses that collision box.
  if unit.selection_box then unit.selection_box=box(unit.selection_box,factor) end
  if unit.sticker_box then unit.sticker_box=box(unit.sticker_box,factor) end
  tint_icons(unit,role)
  local body=corpse(raw,anchor,unit,role,row,factor)
  unit.corpse=body and body.name
  return unit,body
end

-- The role units and their corpses, ready for data:extend.
function generator.units(raw)
  local list={}
  for index,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name=roles.name(role,tier)
      if name and name~=roles.anchor(role,tier) then
        local unit,body=build(raw,role,tier,index)
        list[#list+1]=unit
        list[#list+1]=body
      end
    end
  end
  return list
end

-- The fed-roles mod-data (plan, Shared interfaces): every role unit, the
-- normal spitter's tiers and the vanilla biters as the final data stage
-- built them. A unit without size_in_group fills the engine's default 1 slot.
function generator.catalog(raw)
  local units={}
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name=roles.name(role,tier)
      local unit=name and raw.unit[name]
      if unit then
        units[name]={role=role,tier=tier,chassis=roles.chassis(role),
          slots=unit.ai_settings and unit.ai_settings.size_in_group or 1,price=roles.price(role,tier),
          evolution=roles.UNLOCK[tier],nightmare=tier==5,range=unit.attack_parameters.range,
          strong=roles.strong(role,tier),weak=roles.weak(role,tier)}
      end
    end
  end
  return {units=units}
end
return generator
