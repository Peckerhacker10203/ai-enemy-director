-- Where a party crossed a defense line (rulings T37-11 and T37-12, review 6): behind it
-- only on its other side, and through a hole only within its width and 6 tiles.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
local crossing=require('field.line_crossing')
local exposure=require('field.walk_exposure')

local HOLE={x=170,y=0}
local placed={}
-- A wall of the player at each place, {x, y} from the hole, turned by the angle.
local function walls(list,degrees,kind)
  for _,e in ipairs(placed) do f.bury(e) end
  placed={}
  local r=math.rad(degrees or 0)
  for i,q in ipairs(list) do
    placed[i]=f.entity(kind or 'wall',kind or 'stone-wall',HOLE.x+q[1]*math.cos(r)-q[2]*math.sin(r),HOLE.y+q[1]*math.sin(r)+q[2]*math.cos(r),f.player)
  end
end
-- A line across the way, one wall per tile, with the hole from low to high.
local function line(low,high,first,last)
  local list={}
  for y=first or -30,last or 30 do
    if y<=low or y>=high then list[#list+1]={0,y} end
  end
  return list
end
-- How the walk over the places, {x, y} from the hole, crosses it.
local function of(width,...)
  local track={}
  for i,q in ipairs{...} do track[i]={x=HOLE.x+q[1],y=HOLE.y+q[2]} end
  local how,at=crossing.of(track,{position=HOLE,width=width})
  return how,at and {at.x-HOLE.x,at.y-HOLE.y}
end

walls(line(-2,2))
assert(of(0,{-60,0},{10,0})=='through' and of(0,{-60,0},{4,0})=='through','straight through')
assert(not of(0,{-60,0},{3,0}) and not of(0,{-60,0},{-5,0}) and not of(0,{60,0},{10,0}),'a party before the line is behind it')
assert(of(0,{60,0},{-10,0})=='through','out of the far side')
assert(of(0,{-20,-40},{-2,-2},{10,20})=='through','from aside')
-- From aside to an intact part of the line: the walk ends before it, however far it lies
-- behind the hole as seen from where it came.
for _,y in ipairs{-60,-40,-20,0} do assert(not of(0,{-60,y},{-2,20}),'a party before the line beside the hole is behind it') end
assert(not of(0,{-40,-60},{-3,-4},{-2,20}),'a party that passed the hole is behind the line')
-- In and out again is not behind it, and what counts is where it crossed last.
assert(not of(0,{-40,0},{10,0},{-10,0}),'a party that came out again is inside')
assert(of(0,{-40,20},{10,20},{-10,20},{-10,0},{10,0})=='through')

-- Through the width of the hole and 6 tiles beside, as far as the line stands. Farther on
-- it is another hole of the line, and round its end it is none.
walls(line(-10,10))
assert(of(0,{-40,15.9},{10,15.9})=='through' and of(0,{-40,-15.9},{10,-15.9})=='through','a wide hole')
local how,at=of(0,{-40,16.1},{10,16.1})
assert(how=='beside' and math.abs(at[2]-16.1)<1e-9 and math.abs(at[1])<1e-9,'through the line beside the hole: '..tostring(how))
walls(line(-10,10,-30,12))
assert(not of(0,{-40,18.5},{10,18.5}) and of(0,{-40,15.9},{10,15.9})=='through','round the end of the line')
walls(line(-10,10,-30,9))
assert(of(0,{-40,23},{10,23})=='through' and not of(0,{-40,25},{10,25}),'the hole at the end of the line is open for 24 tiles')

-- In any direction the line runs, with a second row and turrets behind it.
for _,degrees in ipairs{30,45,90,135,200} do
  local list=line(-3,3)
  for i=1,#list do list[#list+1]={1,list[i][2]} end
  walls(list,degrees)
  local r=math.rad(degrees)
  local function turn(x,y) return {x*math.cos(r)-y*math.sin(r),x*math.sin(r)+y*math.cos(r)} end
  assert(of(0,turn(-40,-30),turn(-3,0),turn(12,8))=='through','a line at '..degrees..' degrees')
  assert(not of(0,turn(-40,-30),turn(-3,20)),'before a line at '..degrees..' degrees')
end
-- Turrets far apart are a line too, when nothing stands nearer.
walls({{0,20},{0,-20}},0,'ammo-turret')
assert(of(0,{-40,10},{10,10})=='through' and not of(0,{-40,-60},{-5,15}),'a line of turrets')

-- Nothing stands any more, or one thing, or things without a direction: the line lies
-- across the way, and the hole has its known width.
for _,list in ipairs{{},{{0,5}},{{1,5},{-1,5},{1,7},{-1,7}}} do
  walls(list)
  assert(of(0,{-400,0},{10,0})=='through' and of(0,{-400,5.9},{10,5.9})=='through' and not of(0,{-400,6.1},{10,6.1}),'a hole without a line')
  assert(of(30,{-400,20.9},{10,20.9})=='through' and not of(30,{-400,21.1},{10,21.1}),'a gap of 30 tiles without a line')
end
assert(not crossing.of({HOLE,{x=200,y=0}},{position=HOLE,width=0}),'a party that came from the hole itself')
-- The walls of others are none.
walls(line(-2,2))
for _,e in ipairs(placed) do e.force=f.enemy end
assert(not of(0,{-60,20},{10,20}),'a line of the enemy')

-- Another hole up to 24 tiles beside it counts as the same breach. A party that crossed
-- there, as wide as that one is, is behind the line (review 7).
for _,along in ipairs{9,22,24,30} do
  walls(line(-2,2,-45,45))
  for _,e in ipairs(placed) do
    if math.abs(e.position.y-along)<3 then e.position.x=1e6 end
  end
  local how=of(0,{-40,along},{10,along})
  assert(how=='beside','through a hole '..along..' tiles beside it: '..tostring(how))
end
walls(line(-2,2,-45,45))
assert(not of(0,{-40,30.1},{10,30.1}),'a hole more than 30 tiles beside it')

-- The side a party came from is the one it first crossed the line from: not where it set
-- out, on the inner side of a line it went round (review 7).
walls(line(-2,2,-30,30))
assert(of(0,{20,-200},{-40,-200},{-40,0},{10,0})=='through','round the end of the line and in through the hole')
assert(of(0,{20,-31},{-40,-31},{-40,0},{10,0})=='through' and of(0,{20,-31},{-40,-31},{-40,20},{10,20})=='beside',
  'round the near end of the line')
assert(not of(0,{-40,0},{10,0},{-10,0}) and not of(0,{20,-200},{-40,0},{10,0},{-10,0}),'in and out again')
assert(of(0,{-40,0},{10,0},{-10,0},{10,1})=='through' and of(0,{-40,0},{10,0},{-10,0},{10,20})=='beside','in, out and in again')
assert(not of(0,{-40,0},{10,0},{10,-200},{-40,-200}),'in by the hole and out round the end')
assert(not of(0,{-40,0},{10,0},{10,-200},{-40,-200},{10,-200}),'in by the hole, and last round the end')
assert(of(0,{0,0},{-10,0},{10,0})=='through' and of(0,{-10,0},{0,0},{0,1},{10,0})=='through' and not of(0,{-10,0},{0,0},{-10,1}),
  'places on the line')
-- On a line along the axis, where a place lies on it exactly.
local row={}
for x=3,30 do row[#row+1]={x,0} row[#row+1]={-x,0} end
walls(row)
assert(of(0,{0,-40},{0,0},{0,10})=='through' and of(0,{0,-40},{0,0},{1,0},{0,10})=='through','over a place on the line')
assert(not of(0,{0,-40},{0,0},{0,-10}) and not of(0,{0,0},{0,10}),'up to the line and back, and from the line itself')

-- With nothing left of the line it lies across the last way to the hole, however the
-- party came before: its last place more than 24 tiles from the hole.
walls{}
assert(of(0,{-200,-200},{-30,0},{10,0})=='through' and of(0,{0,-300},{-30,0},{4,0})=='through' and not of(0,{0,-300},{-30,0},{2,0}),
  'a way that bends before the hole')
assert(not of(0,{0,-300},{-24,0},{4,0}) and of(0,{-30,0},{4,0},{4,-100},{200,0})=='through','the approach is not the last place before it')

-- The track: places 2 tiles apart, 64 of them. It gives up those it bends least at, so a
-- long straight way keeps its first and last places, and a bend long ago stays in it.
local track={}
assert(crossing.note(track,{x=0,y=0}) and not crossing.note(track,{x=1.9,y=0}) and crossing.note(track,{x=2,y=0}) and #track==2)
for x=4,400,2 do crossing.note(track,{x=x,y=0}) end
assert(#track==64 and track[1].x==0 and track[2].x==276 and track[64].x==400,'the track keeps '..#track..' from '..track[2].x)
track={}
for x=0,60,2 do crossing.note(track,{x=x,y=0}) end
for y=2,40,2 do crossing.note(track,{x=60,y=y}) end
for x=62,100,2 do crossing.note(track,{x=x,y=40}) end
for y=38,-600,-2 do crossing.note(track,{x=100,y=y}) end
local corners={}
for i,q in ipairs(track) do corners[q.x..','..q.y]=i end
assert(#track==64 and corners['0,0']==1 and corners['60,0']==2 and corners['60,40']==3 and corners['100,40']==4 and corners['100,-600']==64,
  'the track lost its shape')
-- There and back again is a bend as well.
track={}
for x=0,30,2 do crossing.note(track,{x=x,y=0}) end
for x=28,-400,-2 do crossing.note(track,{x=x,y=0}) end
assert(#track==64 and track[2].x==30,'the track forgot where the party turned back: '..track[2].x)
-- So is a long curve of which no step bends: the places left lie all along it.
track={}
for i=0,470 do crossing.note(track,{x=150*math.cos(i/75),y=150*math.sin(i/75)}) end
for i=2,#track do
  local far=((track[i].x-track[i-1].x)^2+(track[i].y-track[i-1].y)^2)^.5
  assert(far<30,'the track cuts a curve of 150 tiles by '..far)
end
local spiral={}
track={}
for i=0,699 do
  spiral[i]={x=(40+i/3)*math.cos(i/60),y=(40+i/3)*math.sin(i/60)}
  crossing.note(track,spiral[i])
end
for i=0,699 do
  local off=math.huge
  for k=2,#track do off=math.min(off,exposure.dist2(spiral[i],track[k-1],track[k])) end
  assert(off<5^2,'the track leaves a spiral by '..off^.5)
end
-- The last place but one may be the one it needs least.
track={}
for i=0,62 do crossing.note(track,{x=i*4,y=i%2*10}) end
crossing.note(track,{x=248,y=-10})
crossing.note(track,{x=248,y=-30})
assert(#track==64 and track[63].x==248 and track[63].y==0 and track[64].y==-30,'the track keeps a place on its straight end')
crossing.note(track,{x=268,y=-30})
assert(#track==64 and track[64].x==268 and track[63].y==-30,'the track forgot its last corner')
local own,bends=crossing.copy(track),{}
for i,q in ipairs(track) do bends[i]=q.bend end
for x=270,600,2 do crossing.note(own,{x=x,y=-30}) end
assert(own[64].x==600 and track[64].x==268,'a copied track is not its own')
for i,q in ipairs(track) do assert(q.bend==bends[i],'a copy changes the track it came from') end
print('PASS a party is behind a line when it crossed it, and came through a hole when it crossed there')
