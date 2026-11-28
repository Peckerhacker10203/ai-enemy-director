local bridge=require('inference.map_session')
local contacts=require('field.contact_map')
local weapons=require('compat.weapons')
local reaction={}

local max_incidents,max_witnesses,max_guns=16,8,4
local lifetime=75
local cooldown={easy=300,medium=240,hard=180,nightmare=120}

local function new_counters()
  return {observed=0,asked=0,applied=0,rejected=0,no_alternative=0,reopened=0,foreign_order=0,saturated=0}
end

function reaction.status()
  local s=storage.fed_turret_fire
  return s and s.counters or new_counters()
end

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

local function observed(unit,gun)
  return unit.valid and gun.valid and unit.surface==gun.surface and unit.force==game.forces.enemy and
    unit.active and contacts.hostile(unit,gun) and
    distance(unit.position,gun.position)<=math.min(36,unit.prototype.vision_distance or 30)^2
end
local function present(u,row)
  if row.gun then return observed(u,row.gun) end
  return u.valid and u.active and u.force==game.forces.enemy and u.surface.index==row.surface and
    distance(u.position,row.impact)<=math.min(36,u.prototype.vision_distance or 30)^2
end

-- Preserve the main command. Only unaffiliated engine patrols and engine-led
-- groups can be temporarily distracted. A script-driven group owns its orders.
local function owner(unit)
  local ai=unit.commandable
  if not ai then return end
  local group=ai.parent_group
  if group then
    if not group.is_script_driven and not group.parent_group then return 'g'..group.unique_id end
    return
  end
  local cmd=ai.command
  if cmd then
    if cmd.type==defines.command.compound and #cmd.commands==1 then cmd=cmd.commands[1] end
    if not unit.ai_settings.allow_try_return_to_spawner or cmd.type~=defines.command.wander or
        cmd.radius~=10 or cmd.ticks_to_wait or cmd.distraction~=defines.distraction.by_enemy then return end
  end
  return ai.spawner and 'n'..ai.spawner.unit_number or 'loose'
end

local function witness(s,row,key,u)
  if row.asked or #row.units>=max_witnesses or s.claims[u.unit_number] or not present(u,row) or (u.health or 0)<=0 or
      owner(u)~=row.owner then return end
  s.claims[u.unit_number]=key
  row.ids[#row.ids+1]=u.unit_number
  row.units[#row.units+1]=u
end

local function remember_gun(row,gun)
  if not gun then return end
  for _,g in ipairs(row.fire) do if g.id==gun.unit_number then return end end
  if #row.fire>=max_guns then row.crossfire=true return end
  local p=weapons.of(gun)
  if not p.offensive or p.range<=0 then return end
  row.fire[#row.fire+1]={id=gun.unit_number,position=gun.position,range=p.range,gun=gun}
end

local function forget(s,key,row)
  for _,id in ipairs(row.ids) do if s.claims[id]==key then s.claims[id]=nil end end
  s.active[key]=nil
end

function reaction.hit(event)
  local unit,gun=event.entity,event.cause
  if unit.type~='unit' or unit.force~=game.forces.enemy or unit.surface.name~='nauvis' or
      unit.surface.peaceful_mode or unit.surface.no_enemies_mode or (event.final_damage_amount or 1)<=0 then return end
  local effect=event.damage_type and event.damage_type.name
  if gun and gun.valid and observed(unit,gun) then
    local p=weapons.of(gun)
    if not p.offensive and not (weapons.mobile_enabled() and p.mobile) then
      if gun.type=='land-mine' then effect='detonation' end
      gun=nil
    end
  else gun=nil end
  if not gun and (not effect or not (weapons.mobile_enabled() or weapons.active('combat-mechanics-overhaul'))) then return end
  if not gun and event.force and (unit.force==event.force or unit.force.get_friend(event.force)
      or unit.force.get_cease_fire(event.force)) then return end
  if not storage.fed_turret_fire then storage.fed_turret_fire={active={},claims={},counters=new_counters()} end
  local s=storage.fed_turret_fire
  local counts=s.counters
  counts.observed=counts.observed+1
  local id=owner(unit)
  if not id then counts.foreign_order=counts.foreign_order+1 return end
  local key=s.claims[unit.unit_number]
  if key then
    local claimed=s.active[key]
    if claimed and claimed.until_tick and event.tick>=claimed.until_tick then forget(s,key,claimed);key=nil end
  end
  if not key then
    key='fire:'..id
    if id:sub(1,1)~='g' then key=key..':'..math.floor(unit.position.x/16)..':'..math.floor(unit.position.y/16) end
  end
  local row=s.active[key]
  if row and row.until_tick and event.tick>=row.until_tick then forget(s,key,row);row=nil end
  if row then
    if row.units and row.owner==id then remember_gun(row,gun);witness(s,row,key,unit) end
    return
  end
  local count=0
  for _ in pairs(s.active) do count=count+1 end
  if count>=max_incidents then counts.saturated=counts.saturated+1 return end
  row={owner=id,gun=gun,surface=unit.surface.index,impact={x=unit.position.x,y=unit.position.y},effect=effect,
    fire={},units={},ids={},seen=event.tick,rules=storage.fed_generation}
  s.active[key]=row
  remember_gun(row,gun)
  witness(s,row,key,unit)
  -- A lethal first hit can still be seen by a surviving neighbour. Bound the
  -- query to a single scan per incident even under continuous automatic fire.
  for _,near in ipairs(unit.surface.find_entities_filtered{position=unit.position,radius=8,type='unit',force=unit.force,limit=16}) do
    witness(s,row,key,near)
  end
end

local function withdrawal(unit,row)
  if row.crossfire then return end
  local gun=row.gun
  local a,b=unit.position,gun.position
  local dx,dy=a.x-b.x,a.y-b.y
  local length=math.sqrt(dx*dx+dy*dy)
  local p=weapons.of(gun)
  if length<0.01 or not p.offensive or p.range<=0 then return end
  local advance=math.max(5,p.range*(gun.quality and gun.quality.range_multiplier or 1)+4-length)
  if advance>math.min(24,unit.prototype.vision_distance or 30) then return end
  local goal={x=a.x+dx*advance/length,y=a.y+dy*advance/length}
  for _,other in ipairs(row.fire) do
    if other.gun then
      -- Receiving a delayed reply cannot reveal movement/destruction beyond
      -- sight. Use the recorded circle there as a conservative uncertainty.
      if observed(unit,other.gun) then
        if weapons.covers(other.gun,goal) then return end
      elseif distance(goal,other.position)<=(other.range+1)^2 then return end
    elseif distance(goal,other.position)<=(other.range+1)^2 then return end
  end
  if not contacts.safe_leg(unit,goal,nil,2) then return end
  return goal
end

local function shelter(unit,row)
  local p=unit.position
  local a=row.gun and row.gun.position or row.impact
  local dx,dy=p.x-a.x,p.y-a.y
  local len=math.sqrt(dx*dx+dy*dy)
  if len<.1 then dx,dy,len=1,0,1 end
  dx,dy=dx/len,dy/len
  local seen=unit.surface.find_entities_filtered{position=p,radius=math.min(36,unit.prototype.vision_distance or 30),
    type=weapons.defenses,limit=48}
  for _,d in ipairs{6,12,18} do
    for _,sign in ipairs{1,-1} do
      local point={x=p.x-dy*d*sign,y=p.y+dx*d*sign}
      if contacts.safe_leg(unit,point,seen) then return point end
    end
  end
end

-- An active native attack distraction can represent a real lure. Preserve
-- explicit movement orders and recheck both distractions when a reply arrives.
local function distraction_id(ai)
  local c=ai and ai.distraction_command
  if not c then return 0 end
  if c.type==defines.command.attack and c.target and c.target.valid then return c.target.unit_number end
end

local function choices(row)
  local valid={}
  local withdraw,strike,side=true,true,true
  local special=not row.gun or weapons.of(row.gun).mobile or
    (weapons.of(row.gun).known and (weapons.of(row.gun).turn_range<1 or weapons.of(row.gun).class=='plasma'))
  for _,u in ipairs(row.units) do
    if present(u,row) and (u.health or 0)>0 and owner(u)==row.owner then
      local ai=u.commandable
      local individual,group=distraction_id(ai),distraction_id(ai.parent_group)
      local before=row.orders and row.orders[u.unit_number]
      if individual and group and (not row.asked or (before and individual==before.individual and group==before.group)) then
        local dest=row.gun and withdrawal(u,row)
        local safe=special and shelter(u,row)
        -- Offer a counterstrike only when already in personal attack range.
        if not row.gun or not contacts.can_strike(u,row.gun) then strike=false end
        if not dest then withdraw=false end
        if not safe then side=false end
        valid[#valid+1]={unit=u,point=dest,side=safe,individual=individual,group=group}
      end
    end
  end
  local options={{id='continue',label='Continue the current order under fire'}}
  if #valid>0 then
    if withdraw then options[#options+1]={id='withdraw',label='Break contact and move beyond the firing turret range'} end
    if strike then options[#options+1]={id='strike',label='Hit the firing turret already inside attack range'} end
    if side then options[#options+1]={id='leave-impact',label='Move sideways to a checked clear position'} end
  end
  return valid,options
end

local function order(id,point,gun)
  if id=='withdraw' or id=='leave-impact' then
    return {type=defines.command.go_to_location,destination=point,radius=1,distraction=defines.distraction.none}
  elseif id=='strike' then
    return {type=defines.command.attack,target=gun,distraction=defines.distraction.none}
  end
end

function reaction.suspend()
  local s=storage.fed_turret_fire
  if not s then return end
  for key,row in pairs(s.active) do
    if row.asked then bridge.cancel('tactic',key) end
  end
  s.active,s.claims={},{}
end

local function finish(s,row,key,tick,rules,ok)
  if row.asked then bridge.cancel('tactic',key) end
  local c=s.counters
  if ok then c.applied=c.applied+1; bridge.applied('tactic') else c.rejected=c.rejected+1 end
  s.active[key]={until_tick=tick+(cooldown[rules.difficulty] or 180),ids=row.ids}
end

function reaction.update(tick,rules)
  local s=storage.fed_turret_fire
  if not s then return end
  local link=storage.fed_link
  for key,row in pairs(s.active) do
    if row.until_tick then
      if tick>=row.until_tick then forget(s,key,row) end
    elseif (row.gun and (not row.gun.valid or row.gun.surface.peaceful_mode or row.gun.surface.no_enemies_mode)) or
        (not row.gun and (not row.units[1] or not row.units[1].valid or row.units[1].surface.peaceful_mode or row.units[1].surface.no_enemies_mode)) or
        not link or not link.roles or link.roles.tactic~='ready' or storage.fed_generation~=row.rules or
        (row.asked and (link.session~=row.session or tick>row.asked+lifetime)) or
        (not row.asked and tick>row.seen+lifetime) then
      if row.blocked and not row.asked then
        s.counters.no_alternative=(s.counters.no_alternative or 0)+1
      end
      finish(s,row,key,tick,rules,false)
    else
      local choice,gen
      if row.asked then choice,gen=bridge.take('tactic',key,tick) end
      if choice or (not row.asked and tick>=(row.next_check or row.seen)) then
        local members,options=choices(row)
        if choice then
          local valid=false
          for _,o in ipairs(options) do if o.id==choice then valid=true end end
          valid=valid and #members>0 and gen==row.rules
          if valid and choice~='continue' then
            -- Native members can already be engaged independently of their group's order.
            -- Apply a single Laya decision as temporary distractions to observed survivors.
            for _,m in ipairs(members) do m.unit.commandable.set_distraction_command(order(choice,choice=='leave-impact' and m.side or m.point,row.gun)) end
          end
          finish(s,row,key,tick,rules,valid)
        elseif #members==0 then
          if row.blocked then s.counters.no_alternative=(s.counters.no_alternative or 0)+1 end
          finish(s,row,key,tick,rules,false)
        elseif #options<2 then
          -- The survivors can move between hits. Keep the original deadline
          -- and recheck their local options at most once per 15 ticks.
          row.blocked,row.next_check=true,tick+15
        else
          local healthy=0
          for _,m in ipairs(members) do if m.unit.get_health_ratio and m.unit.get_health_ratio()>=0.5 then healthy=healthy+1 end end
          local seen
          if row.gun then
            local profile=weapons.of(row.gun)
            local detail=profile.standard and '' or (' ('..profile.class..')')
            seen='The group saw '..row.gun.name..detail..' fire.'
          else
            seen='Local '..tostring(row.effect):sub(1,32)..' impact; source unknown.'
          end
          local state=string.format("%s %d local survivors, %d at half health or higher. Preserve the group if continuing exposes it to further losses.",seen,#members,healthy)
          if bridge.request('tactic',key,row.rules,tick,lifetime,state,options,contacts.sector(members[1].unit.position)) then
            if row.blocked then s.counters.reopened=(s.counters.reopened or 0)+1 end
            row.asked,row.session=tick,link.session
            row.orders={}
            for _,m in ipairs(members) do row.orders[m.unit.unit_number]={individual=m.individual,group=m.group} end
            s.counters.asked=s.counters.asked+1
          else finish(s,row,key,tick,rules,false) end
        end
      end
    end
  end
end

return reaction
