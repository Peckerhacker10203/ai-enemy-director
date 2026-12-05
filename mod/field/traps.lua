-- Traps (spec 5.2.7, ruling T37-12): the gaps and breaches in which waves of the
-- base died, remembered for good. A way in within 24 tiles of one is that trap
-- (traps.at): no weak point, no corridor leads through it, and a walk that passes it
-- carries the slots lost there.
--
-- * book.traps={{position, seen, lost}}, the newest first, 32 at most. A trap comes
--   from survivors (wave_notes.deliver) or from the second wave sent in that did not
--   come back; what dies in it later adds to it. seen is the tick of its last proof.
-- * book.lost_ways={{position, wave, seen, lost}}, as many: the ways of the waves that
--   did not come back, by the id a wave was sent under: both halves of a split wave
--   are one. A wave that its base knows to have destroyed something behind the place
--   ends them (traps.won).
-- * It ends with a wave that comes back alive from behind it after destroying
--   something there (traps.clear), or once a unit saw its turrets gone
--   (trail.open_traps).
local exposure=require('field.walk_exposure')
local traps={radius=24,limit=32}

local RADIUS,LIMIT=traps.radius,traps.limit

local function near(a,b) return (a.x-b.x)^2+(a.y-b.y)^2<=RADIUS^2 end

local function find(list,p)
  for i,row in ipairs(list or {}) do
    if near(row.position,p) then return row,i end
  end
end

-- The row leads the list of the book.
local function put(book,name,row)
  local list=book[name] or {}
  book[name]=list
  table.insert(list,1,row)
  list[LIMIT+1]=nil
end

-- The trap the place belongs to, or nil.
function traps.at(book,p) return (find(book.traps,p)) end

-- The traps of the book as a walk meets them: {position, reach, lost}.
function traps.circles(book)
  local list={}
  for i,row in ipairs(book.traps or {}) do list[i]={position=row.position,reach=RADIUS,lost=row.lost} end
  return list
end

-- The slots lost in the traps that the walk along the path enters, and the tiles of it
-- inside them.
function traps.exposure(book,path)
  local entered,lost={},0
  for _,c in ipairs(traps.circles(book)) do
    if exposure.within(c,path)>0 then entered[#entered+1],lost=c,lost+c.lost end
  end
  return lost,exposure.length(entered,path)
end

-- Slots were lost in the trap at the place.
function traps.file(book,p,lost,tick)
  local row,i=find(book.traps,p)
  if row then table.remove(book.traps,i) else row={position={x=p.x,y=p.y},seen=tick,lost=0} end
  row.lost,row.seen=row.lost+lost,math.max(row.seen,tick)
  put(book,'traps',row)
end

-- The wave sent in through the place did not come back.
function traps.lose(book,p,wave,lost,tick)
  if traps.at(book,p) then return traps.file(book,p,lost,tick) end
  local row,i=find(book.lost_ways,p)
  if not row then return put(book,'lost_ways',{position={x=p.x,y=p.y},wave=wave,seen=tick,lost=lost}) end
  row.lost=row.lost+lost
  if row.wave==wave then return end
  table.remove(book.lost_ways,i)
  traps.file(book,p,row.lost,tick)
end

local function drop(list,p)
  for i=#(list or {}),1,-1 do
    if near(list[i].position,p) then table.remove(list,i) end
  end
end

-- A wave destroyed something behind the place: those lost there before it do not count.
function traps.won(book,p) drop(book.lost_ways,p) end

-- It came back as well: the place is no trap.
function traps.clear(book,p)
  drop(book.traps,p)
  traps.won(book,p)
end

return traps
