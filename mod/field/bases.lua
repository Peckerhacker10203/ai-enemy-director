-- Nests of one enemy base act as one unit: they share one notebook and raid
-- together. A registered nest joins the nearest anchor within 32 tiles that
-- has room, or founds a base at its own position. Anchors never move and a
-- nest never joins through another member, so a base cannot chain across the
-- map: its members lie within 64 tiles of each other and number at most 16.
-- A registry entry names its base in entry.base; the base lists its members
-- by unit number. Bases are indexed by the 64-tile cell of their anchor.
local contacts=require('field.contact_map')
-- A notebook card stays current for report_ticks after it was seen. What is
-- older, up to memory_ticks, still stands for what rarely moves: the direction
-- of a wave, a turret to keep clear of, a gap in a line.
local bases={anchor_radius=32,member_limit=16,cell_size=64,report_ticks=9600,memory_ticks=36000,
  dated_sectors=32,lure_spots=16}
local RADIUS,MEMBERS,CELL=bases.anchor_radius,bases.member_limit,bases.cell_size

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function spot(row) return string.format('%.17g,%.17g',row.position.x,row.position.y) end
local function cell_of(p) return math.floor(p.x/CELL),math.floor(p.y/CELL) end
local function cell_key(surface,x,y) return surface..':'..x..':'..y end

local function entry_of(s,nest)
  if not (s and s.index and contacts.is_nest(nest)) then return end
  local e=s.nests[s.index[nest.unit_number] or 0]
  if e and e.nest==nest then return e end
end

-- A defense sighting of a book counts as a standing turret: no unit saw it
-- destroyed, and no scout found its spot empty (unconfirmed) since.
function bases.standing(d) return not d.destroyed and not d.unconfirmed end

function bases.get(s,id)
  return id and s and s.bases and s.bases[id]
end

function bases.of(s,nest)
  local e=entry_of(s,nest)
  return e and bases.get(s,e.base)
end

function bases.book(s,nest)
  local base=bases.of(s,nest)
  return base and base.book,base
end

-- Every base's notebook, in base order.
function bases.books(s)
  local ids={}
  for id in pairs(s and s.bases or {}) do ids[#ids+1]=id end
  table.sort(ids)
  local books={}
  for i,id in ipairs(ids) do books[i]=s.bases[id].book end
  return books
end

function bases.members(s,base)
  local list={}
  for _,id in ipairs(base and base.members or {}) do
    local e=s.nests[s.index[id] or 0]
    if e then list[#list+1]=e end
  end
  return list
end

local function living(n) return contacts.is_nest(n) and n.active end

-- The living members on the unit's surface with their positions, nearest first;
-- equal distances go to the lower unit number.
function bases.homes(s,base,unit)
  local here,surface,list=unit.position,unit.surface,{}
  for _,e in ipairs(bases.members(s,base)) do
    local n=e.nest
    if living(n) and n.surface==surface then
      local p=n.position
      list[#list+1]={nest=n,id=n.unit_number,position=p,distance=distance(p,here)}
    end
  end
  table.sort(list,function(a,b)
    if a.distance~=b.distance then return a.distance<b.distance end
    return a.id<b.id
  end)
  return list
end

function bases.home(s,base,unit)
  local nearest=bases.homes(s,base,unit)[1]
  return nearest and nearest.nest
end

-- Other bases with a living member within the radius of the nest, each
-- represented by its member nearest to the nest (ties by unit number).
local function nearest_members(s,own,nest,radius)
  local p,surface=nest.position,nest.surface.index
  local cx,cy=cell_of(p)
  local reach=math.ceil((radius+RADIUS)/CELL)
  local found={}
  for dy=-reach,reach do
    for dx=-reach,reach do
      for _,id in ipairs(s.base_cells and s.base_cells[cell_key(surface,cx+dx,cy+dy)] or {}) do
        local base=s.bases[id]
        if base~=own then
          local best,nearest
          for _,e in ipairs(bases.members(s,base)) do
            local n=e.nest
            if living(n) then
              local d=distance(n.position,p)
              if d<=radius^2 and (not best or d<nearest) then best,nearest=n,d end
            end
          end
          if best then found[#found+1]={base=base,nest=best,d=nearest} end
        end
      end
    end
  end
  return found
end

-- Other bases within the radius of this base. Each is linked by the closest
-- pair of a living member here and a living member there, ties by the
-- sending, then the receiving unit number; nearest links first.
function bases.links(s,base,radius)
  local best={}
  for _,e in ipairs(bases.members(s,base)) do
    local from=e.nest
    if living(from) then
      for _,row in ipairs(nearest_members(s,base,from,radius)) do
        local old=best[row.base.id]
        if not old or row.d<old.d then best[row.base.id]={base=row.base,from=from,to=row.nest,d=row.d} end
      end
    end
  end
  local links={}
  for _,link in pairs(best) do links[#links+1]=link end
  table.sort(links,function(a,b)
    if a.d~=b.d then return a.d<b.d end
    if a.from~=b.from then return a.from.unit_number<b.from.unit_number end
    return a.to.unit_number<b.to.unit_number
  end)
  return links
end

local function new_book() return {cards={},defenses={},visits={},radars={},alarms={},connections={}} end

function bases.assign(s,entry)
  local known=bases.get(s,entry.base)
  if known then return known end
  local nest=entry.nest
  if not contacts.is_nest(nest) then return end
  s.bases,s.base_cells=s.bases or {},s.base_cells or {}
  local p,surface=nest.position,nest.surface.index
  local cx,cy=cell_of(p)
  local chosen,nearest
  for dy=-1,1 do
    for dx=-1,1 do
      for _,id in ipairs(s.base_cells[cell_key(surface,cx+dx,cy+dy)] or {}) do
        local base=s.bases[id]
        local d=distance(base.anchor,p)
        if #base.members<MEMBERS and d<=RADIUS^2 and (not chosen or d<nearest or (d==nearest and id<chosen.id)) then
          chosen,nearest=base,d
        end
      end
    end
  end
  if not chosen then
    local id=s.next_base or 1
    s.next_base=id+1
    chosen={id=id,anchor={x=p.x,y=p.y},surface=surface,members={},book=new_book()}
    s.bases[id]=chosen
    local key=cell_key(surface,cx,cy)
    local list=s.base_cells[key] or {}
    list[#list+1]=id
    s.base_cells[key]=list
  end
  local at=#chosen.members+1
  for i,id in ipairs(chosen.members) do
    if id>entry.id then at=i break end
  end
  table.insert(chosen.members,at,entry.id)
  entry.base=chosen.id
  return chosen
end

-- A base without members dissolves with everything its notebook held.
function bases.remove(s,unit_number)
  local e=s and s.index and s.nests[s.index[unit_number] or 0]
  local base=e and bases.get(s,e.base)
  if not base then return end
  e.base=nil
  for i,id in ipairs(base.members) do
    if id==unit_number then table.remove(base.members,i) break end
  end
  if #base.members>0 then return end
  s.bases[base.id]=nil
  local key=cell_key(base.surface,cell_of(base.anchor))
  local list=s.base_cells[key]
  for i,id in ipairs(list) do
    if id==base.id then table.remove(list,i) break end
  end
  if #list==0 then s.base_cells[key]=nil end
end

-- Registered nests without a base join one in unit-number order.
function bases.migrate(s)
  local entries={}
  for _,e in ipairs(s and s.nests or {}) do
    if not bases.get(s,e.base) then e.base=nil;entries[#entries+1]=e end
  end
  table.sort(entries,function(a,b) return a.id<b.id end)
  for _,e in ipairs(entries) do bases.assign(s,e) end
  for _,op in pairs(s and s.missions or {}) do
    if not op.base then
      local base=bases.of(s,op.nest)
      op.base=base and base.id
    end
  end
end

-- A dated sector of a list {[sector]={seen=tick}} in a party's notes or a book:
-- the 32 newest sectors (ties: the lower name).
local function note_sector(holder,list,sector,seen)
  local rows=holder[list] or {}
  holder[list]=rows
  if rows[sector] and rows[sector].seen>=seen then return end
  rows[sector]={seen=seen}
  local count,last=0
  for name,row in pairs(rows) do
    count=count+1
    if not last or row.seen<rows[last].seen or row.seen==rows[last].seen and name>last then last=name end
  end
  if count>bases.dated_sectors then rows[last]=nil end
end

-- Water a unit saw across the approach to a target sector (spec 5.5.1).
function bases.note_water(holder,sector,seen) note_sector(holder,'water',sector,seen) end

-- A target sector a wave could not walk to (spec 5.2.3), or where it attacked without
-- headway (ruling T37-15).
function bases.note_unreachable(holder,sector,seen) note_sector(holder,'unreachable',sector,seen) end

-- Merge two dated lists newest first, within the limit. Rows with the same
-- identity keep the newer copy; equal dates keep the order of arrival.
function bases.merge(into,from,limit,date,identity)
  local rows,at={},{}
  for _,list in ipairs{into or {},from or {}} do
    for _,row in ipairs(list) do
      local key=identity and identity(row)
      local i=key~=nil and at[key]
      if i then
        if (row[date] or -1)>(rows[i].row[date] or -1) then rows[i].row=row end
      else
        rows[#rows+1]={row=row,order=#rows+1}
        if key~=nil then at[key]=#rows end
      end
    end
  end
  table.sort(rows,function(a,b)
    local da,db=a.row[date] or -1,b.row[date] or -1
    if da~=db then return da>db end
    return a.order<b.order
  end)
  local result={}
  for i=1,math.min(limit,#rows) do result[i]=rows[i].row end
  return result
end

-- The spots where a wave found only the single building it was sent to (spec
-- 5.7.6): book.lures={{position, seen}}, newest first, one row per spot and 16
-- in all. Each is a lure for 36,000 ticks.
function bases.note_lure(book,position,seen)
  book.lures=bases.merge(book.lures,{{position={x=position.x,y=position.y},seen=seen}},bases.lure_spots,'seen',spot)
end
function bases.lures(book,tick)
  local list={}
  for _,row in ipairs(book.lures or {}) do
    if tick-row.seen<=bases.memory_ticks then list[#list+1]=row end
  end
  return list
end

return bases
