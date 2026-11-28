-- Knowledge belonging to each nest. Native construction events contain no
-- parent ID, so a daughter is linked only to a single witnessed migration.
local contacts=require("field.contact_map")
local sites={}
local observer_limit=512

local function index(st,e,protected)
  if protected then
    st.protected[#st.protected+1]=e.id;e.protected_slot=#st.protected
  elseif #st.order<observer_limit then
    st.order[#st.order+1]=e.id;e.observer_slot=#st.order
  else
    local at=st.replace
    st.sites[st.order[at]]=nil
    st.order[at]=e.id;e.observer_slot=at
    st.replace=at%observer_limit+1
  end
end

local function remove_slot(st,list,e,field)
  local slot=e[field]
  if not slot then return end
  local last=st.sites[list[#list]]
  if last~=e then list[slot]=last.id;last[field]=slot end
  list[#list]=nil;e[field]=nil
end

local function keep(e,tick)
  return e.parent or #e.children>0 or (e.relief and #e.relief>0) or e.mission or e.incoming or (e.worm and e.worm.valid)
    or tick<(e.role_expires or 0) or tick<(e.ready or 0) or tick<(e.build_ready or 0)
end

function sites.state()
  if not storage.fed_colonies then
    storage.fed_colonies={sites={},order={},protected={},replace=1,visit=1,arrivals={},missions={},claims={},
      counts={delivered=0,failed=0,built=0}}
  end
  local st=storage.fed_colonies
  if not st.protected then
    -- The former single ring has at most 512 entries. Migrate only once.
    local old=st.order
    st.order={};st.protected={};st.replace=1;st.visit=1
    for _,id in ipairs(old) do
      local e=st.sites[id]
      if e then
        index(st,e,keep(e,game.tick or 0))
        for i,child_id in ipairs(e.children) do
          local child=st.sites[child_id];if child then child.child_slot=i end
        end
      end
    end
  end
  return st
end

function sites.copy(p) return {x=p.x,y=p.y} end
function sites.distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

function sites.usable(n)
  return contacts.is_nest(n) and n.active and not n.surface.no_enemies_mode and not n.surface.peaceful_mode
end

function sites.expanding()
  return game.map_settings and game.map_settings.enemy_expansion and game.map_settings.enemy_expansion.enabled
end

function sites.get(n)
  if not sites.usable(n) then return end
  local st=sites.state()
  local id=n.unit_number
  local e=st.sites[id]
  if e then return e end
  e={nest=n,id=id,children={},mines={},clearings={},role="ordinary",failed=0}
  index(st,e,false)
  st.sites[id]=e
  return e
end

function sites.protect(e)
  if e.protected_slot then return end
  local st=sites.state()
  remove_slot(st,st.order,e,"observer_slot")
  index(st,e,true)
end

local function scan_protected(tick,cursor)
  if not storage.fed_colonies then return end
  local st=sites.state()
  if #st.protected==0 then return end
  local at=st[cursor] or 1
  if at>#st.protected then at=1 end
  st[cursor]=at
  local e=st.sites[st.protected[at]]
  if not e.nest.valid and not e.mission and not e.incoming then
    local parent=st.sites[e.parent]
    if parent and e.child_slot then
      local last_id=parent.children[#parent.children]
      parent.children[e.child_slot]=last_id
      local last=st.sites[last_id];if last then last.child_slot=e.child_slot end
      parent.children[#parent.children]=nil
    end
    remove_slot(st,st.protected,e,"protected_slot")
    st.sites[e.id]=nil
  elseif not keep(e,tick) then
    remove_slot(st,st.protected,e,"protected_slot")
    index(st,e,false)
  else
    st[cursor]=at%#st.protected+1
    if sites.usable(e.nest) then return e.nest end
  end
end

-- Independent scheduling and collection cursors. A disabled colony profile
-- still releases destroyed families while the map's observation system runs.
function sites.next_origin(tick) return scan_protected(tick,"visit") end

local function collect(tick)
  local st=sites.state()
  if not st.collected or tick-st.collected>=60 then
    st.collected=tick
    scan_protected(tick,"sweep")
  end
end

local function link(parent,child,tick)
  if not sites.usable(parent) or not sites.usable(child) or parent==child then return end
  local st=sites.state()
  local existing=st.sites[child.unit_number]
  if existing and existing.parent then return end
  local a=sites.get(parent)
  sites.protect(a)
  local b=sites.get(child)
  sites.protect(b)
  b.parent=a.id
  b.supplied=false
  b.next_supply=tick
  a.children[#a.children+1]=b.id
  b.child_slot=#a.children
  return true
end
sites.link=link

function sites.on_build_arrived(event)
  if not sites.expanding() then return end
  local group,unit=event.group,event.unit
  local origins,origin,position,surface={},nil,nil,nil
  local uncertain=false
  local common=group and group.valid and group.spawner
  local function inspect(u)
    if not (u and u.valid and u.type=="unit" and u.force==game.forces.enemy and u.surface.name=="nauvis"
      and not u.surface.no_enemies_mode and not u.surface.peaceful_mode) then return end
    position=position or sites.copy(u.position)
    surface=u.surface.index
    local n=(u.commandable and u.commandable.spawner) or common
    if sites.usable(n) and n.surface==u.surface then origins[n.unit_number]=true;origin=n else uncertain=true end
  end
  if group and group.valid then
    for _,u in ipairs(group.members) do inspect(u) end
  else inspect(unit) end
  if not position then return end
  local first=next(origins)
  local unique=first and next(origins,first)==nil and not uncertain
  local arrivals=sites.state().arrivals
  for i=#arrivals,1,-1 do if event.tick-arrivals[i].tick>3600 then table.remove(arrivals,i) end end
  if #arrivals>=32 then table.remove(arrivals,1) end
  arrivals[#arrivals+1]={mother=unique and origin or nil,p=position,tick=event.tick,surface=surface}
end

function sites.on_built(event)
  local n=event.entity
  if not sites.usable(n) or not sites.expanding() then return end
  collect(event.tick)
  local record=sites.get(n)
  if not record or record.registered then return end
  record.registered=true
  local match
  for _,a in ipairs(sites.state().arrivals) do
    if event.tick-a.tick<=3600 and a.surface==n.surface.index and sites.distance(a.p,n.position)<=20^2 then
      if not sites.usable(a.mother) or (match and match~=a.mother) then return end
      match=a.mother
    end
  end
  if match then link(match,n,event.tick) end
end

function sites.sample(n,tick)
  collect(tick)
  local e=sites.get(n)
  if e and e.role_expires and tick>=e.role_expires then e.role="ordinary";e.role_expires=nil end
  if not e or (e.sampled and tick-e.sampled<600) or not n.surface.get_pollution then return end
  e.sampled=tick
  local value=n.surface.get_pollution(n.position)
  if value>=20 then
    e.dirty=math.min(3,(e.dirty or 0)+1);e.clean=0
  elseif value<=8 then
    e.clean=math.min(3,(e.clean or 0)+1);e.dirty=0
  else e.dirty=0;e.clean=0 end
  if e.dirty==3 then e.stressed=true elseif e.clean==3 then e.stressed=false end
end

function sites.on_damage(event)
  local n,source=event.entity,event.cause
  if not sites.usable(n) or not (source and source.valid and source.surface==n.surface)
      or source.force==n.force or source.force==game.forces.neutral
      or n.force.get_friend(source.force) or n.force.get_cease_fire(source.force)
      or sites.distance(n.position,source.position)>36^2 or event.final_damage_amount<=0 then return end
  local e=sites.get(n)
  if not e then return end
  local dx,dy=source.position.x-n.position.x,source.position.y-n.position.y
  local x,y=0,0
  if math.abs(dx)>=math.abs(dy) then x=dx<0 and -1 or 1 else y=dy<0 and -1 or 1 end
  local last=e.threat
  if last and event.tick-last.tick<60 then return end
  local repeated=last and last.x==x and last.y==y and event.tick-last.tick<=1800
  e.threat={x=x,y=y,p=sites.copy(source.position),tick=event.tick,count=repeated and math.min(3,last.count+1) or 1}
end

local function stash(list,item)
  for i=#list,1,-1 do
    if sites.distance(list[i].p,item.p)<=3^2 then
      if list[i].seen>item.seen then return end
      table.remove(list,i)
    end
  end
  table.insert(list,1,item)
  if #list>4 then table.remove(list) end
end

-- Sight travels as a plain snapshot with the traveller. Reading this function
-- away from the nest never writes back into its knowledge.
function sites.observe(n,u,tick)
  local e=sites.get(n)
  if not e or not (u and u.valid and u.surface==n.surface and u.force==n.force) then return end
  local report={tick=tick,origin=n.unit_number,mines={},cleared={}}
  local drills=u.surface.find_entities_filtered{position=u.position,radius=14,type="mining-drill",limit=12}
  for _,d in ipairs(drills) do
    if d.valid and d.force~=n.force and d.force~=game.forces.neutral and not n.force.get_friend(d.force)
        and not n.force.get_cease_fire(d.force) then report.mines[#report.mines+1]=sites.copy(d.position) end
  end
  for _,known in ipairs(e.mines) do
    if sites.distance(u.position,known.p)<=8^2 then
      local empty=true
      for _,p in ipairs(report.mines) do if sites.distance(p,known.p)<=4^2 then empty=false end end
      if empty then report.cleared[#report.cleared+1]=sites.copy(known.p) end
    end
  end
  if #report.mines+#report.cleared>0 then return report end
end

function sites.deliver(n,r,tick)
  if not sites.usable(n) or not r or r.origin~=n.unit_number or r.tick>tick or tick-r.tick>3600 then return end
  local e=sites.get(n)
  if not e then return end
  for _,p in ipairs(r.mines) do
    stash(e.mines,{p=p,seen=r.tick})
    for i=#e.clearings,1,-1 do
      if sites.distance(e.clearings[i].p,p)<=4^2 and e.clearings[i].seen<=r.tick then table.remove(e.clearings,i) end
    end
  end
  for _,p in ipairs(r.cleared) do
    for _,m in ipairs(e.mines) do
      if sites.distance(m.p,p)<=4^2 and m.seen<r.tick then stash(e.clearings,{p=p,seen=r.tick}) break end
    end
  end
end

return sites
