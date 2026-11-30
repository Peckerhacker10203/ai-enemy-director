package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- A fresh world and registry. The modules keep no state of their own.
local function world()
  local f=fixture()
  defines.group_state={moving=1,finished=4}
  local combat=require('field.engagements')
  local s=combat.state()
  local function nest(x,y)
    local n=f.entity('unit-spawner','biter-spawner',x,y,f.enemy)
    combat.on_spawned{entity=n}
    return n
  end
  return f,s,nest,require('field.bases')
end

-- Membership: nearest anchor within 32 tiles with room, never by chaining.
do
  local function grid()
    local _,s,nest,bases=world()
    local nests={}
    for y=0,19 do
      for x=0,19 do nests[#nests+1]=nest(x*10,y*10) end
    end
    return s,nests,bases
  end
  local s,nests,bases=grid()
  local count,assignment=0,{}
  for id,base in pairs(s.bases) do
    count=count+1
    assert(#base.members>=1 and #base.members<=bases.member_limit,'a base holds 1 to 16 nests')
    for i,member in ipairs(bases.members(s,base)) do
      assert(distance(member.nest.position,base.anchor)<=bases.anchor_radius^2,'a member lies beyond its anchor radius')
      assert(member.base==id and (i==1 or base.members[i-1]<member.id),'members are listed by unit number')
      for _,other in ipairs(bases.members(s,base)) do
        assert(distance(member.nest.position,other.nest.position)<=64^2,'members chained beyond 64 tiles')
      end
    end
  end
  for _,n in ipairs(nests) do
    local base=assert(bases.of(s,n),'a registered nest has no base')
    assignment[n.unit_number]=base.id
  end
  assert(count>1,'a field of nests became one base')
  local again,repeated=grid()
  for i,n in ipairs(repeated) do
    assert(bases.of(again,n).id==assignment[nests[i].unit_number],'base assignment is not deterministic')
  end
end

-- Ties go to the lower base id; a full base admits no seventeenth nest.
do
  local _,s,nest,bases=world()
  local west,east=nest(0,0),nest(40,0)
  local middle=nest(20,0)
  assert(bases.of(s,west).id==1 and bases.of(s,east).id==2 and bases.of(s,middle).id==1,'a tie went to the higher base id')
  for i=1,14 do nest(-1,i) end
  assert(#bases.of(s,west).members==16)
  local late=nest(0,-5)
  assert(bases.of(s,late).id~=1 and bases.of(s,late).anchor.y==-5,'a full base took another member')
end

-- One shared notebook; an empty base dissolves with its knowledge.
do
  local f,s,nest,bases=world()
  local intel=require('field.intelligence')
  local a,b=nest(0,0),nest(20,0)
  local target=f.entity('radar','radar',90,0,f.player)
  intel.impact(s,a,target,100)
  local book=bases.book(s,b)
  assert(book==bases.book(s,a) and #book.cards==1 and book.cards[1].id==target.unit_number,
    'a card delivered at one member is not visible from another')
  local id=bases.of(s,a).id
  a.valid=false
  bases.remove(s,a.unit_number)
  assert(bases.book(s,b)==book,'a living member lost the shared notebook')
  b.valid=false
  bases.remove(s,b.unit_number)
  assert(not s.bases[id] and next(s.base_cells)==nil,'an empty base kept its knowledge')
  local newcomer=nest(5,0)
  assert(#bases.book(s,newcomer).cards==0 and bases.of(s,newcomer).id~=id,'a dissolved base passed on its notebook')
end

-- The origin dies mid-trip: the scout reports to the nearest living member.
do
  local f,s,nest,bases=world()
  local trips=require('field.missions')
  local intel=require('field.intelligence')
  local rules={difficulty='medium',recruit_limit=1,reserve=false,alternate_route=false,experience=false}
  local origin,sister=nest(0,0),nest(0,20)
  for _=1,3 do f.guard(origin,'small-biter') end
  local spec
  for _,v in ipairs(intel.propose(s,origin,100,rules)) do if v.kind=='scout' then spec=v end end
  local id=assert(trips.launch(s,spec,rules,100))
  local trip=s.missions[id]
  assert(trip.base==bases.of(s,origin).id)
  local target=f.entity('radar','radar',spec.position.x+10,spec.position.y,f.player)
  origin.valid=false
  bases.remove(s,origin.unit_number)
  trip.scout.position={x=spec.position.x,y=spec.position.y}
  assert(trips.update(s,115,rules)[id],'the trip ended with its origin')
  assert(trip.nest==sister and trip.field_notes.stage=='home' and trip.destination.y==20,
    'the scout did not turn to the living member')
  trip.scout.position={x=0,y=20}
  assert(not trips.update(s,130,rules)[id] and not s.missions[id])
  local book=bases.book(s,sister)
  assert(#book.cards==1 and book.cards[1].id==target.unit_number,'the report did not reach the base')
end

-- Raids draw from the base's members first, then from other neighbors.
do
  local f,s,nest,bases=world()
  local front=require('campaign.front_recruits')
  local far=nest(-40,0)
  local origin=nest(0,0)
  local outsider=nest(-25,0)
  local member=nest(28,0)
  assert(bases.of(s,member)==bases.of(s,origin) and bases.of(s,outsider)==bases.of(s,far),'unexpected bases')
  for _,n in ipairs{origin,outsider,member,far} do
    for _=1,3 do f.guard(n,'small-biter') end
  end
  local rules={recruit_limit=4,reserve=false,difficulty='medium',experience=false}
  local count,units=front.capacity(s,origin,nil,100,rules,{})
  assert(count==4)
  local homes={origin,member,outsider,far}
  for i,u in ipairs(units) do
    assert(u.position.x==homes[i].position.x+1,'recruit '..i..' did not come from the expected nest')
  end
end

-- A base offers at most two card missions per draft, the same from every
-- member, each leaving from the member nearest the card with a recruit to spare.
do
  local f,s,nest,bases=world()
  local intel=require('field.intelligence')
  local rules={difficulty='medium',recruit_limit=1,reserve=false,alternate_route=false,experience=false}
  local a,b,c=nest(0,0),nest(20,0),nest(0,20)
  for i=1,5 do intel.impact(s,a,f.entity('radar','radar',100+i*10,0,f.player),100) end
  for _=1,3 do f.guard(c,'small-biter') end
  local function cards(n)
    local list={}
    for _,v in ipairs(intel.propose(s,n,200,rules)) do
      if v.kind=='lead' or v.kind=='search' then list[#list+1]=v end
    end
    return list
  end
  local first=cards(a)
  assert(#first==2,'a base offered '..#first..' card missions')
  for _,n in ipairs{b,c} do
    local other=cards(n)
    assert(#other==2 and other[1].id==first[1].id and other[2].id==first[2].id,'members offered different card missions')
  end
  assert(first[1].nest==c,'the only member with a spare recruit was not the origin')
  for _=1,3 do f.guard(b,'small-biter') end
  local nearer=cards(a)
  assert(nearer[1].nest==b and nearer[1].contact_id==first[1].contact_id,'the nearest member with surplus was not the origin')
  s.missions={[1]={base=bases.of(s,a).id,spec=nearer[1]}}
  local rest=cards(c)
  assert(#rest==2 and rest[1].contact_id~=nearer[1].contact_id and rest[2].contact_id~=nearer[1].contact_id,
    'a card the base already pursues was offered again')
end

-- A chosen card mission launches from its offered origin while that member
-- can still send, even when a nearer member gained a spare recruit since.
do
  local f,s,nest,bases=world()
  local intel=require('field.intelligence')
  local trips=require('field.missions')
  local rules={difficulty='medium',recruit_limit=1,reserve=false,alternate_route=false,experience=false}
  local a,b,c=nest(0,0),nest(20,0),nest(0,20)
  intel.impact(s,a,f.entity('radar','radar',120,0,f.player),100)
  local guards={}
  for i=1,3 do guards[i]=f.guard(c,'small-biter') end
  local offered
  for _,v in ipairs(intel.propose(s,a,200,rules)) do if v.kind=='lead' then offered=v end end
  assert(offered and offered.nest==c)
  for _=1,3 do f.guard(b,'small-biter') end
  for _,v in ipairs(intel.propose(s,a,210,rules)) do
    if v.kind=='lead' then assert(v.nest==b and v.id~=offered.id,'the nearer member did not become the origin') end
  end
  local spent={}
  for k,v in pairs(offered) do spent[k]=v end
  guards[1].valid=false
  assert(not intel.eligible(s,spent,210,rules),'an offered origin without a spare recruit stayed eligible')
  guards[1].valid=true
  local id=assert(trips.launch(s,offered,rules,210),'the chosen mission did not launch from its offered origin')
  assert(s.missions[id].nest==c and s.missions[id].spec.id==offered.id)
end

-- Relays carry reports only to other bases, once per base: every member
-- offers the same relay between the closest pair of members.
do
  local f,s,nest,bases=world()
  local intel=require('field.intelligence')
  local rules={difficulty='medium',recruit_limit=1,reserve=true,alternate_route=false,experience=false}
  local a,b,c=nest(0,0),nest(20,0),nest(0,20)
  local stranger=nest(100,0)
  local farther=nest(110,10)
  assert(bases.of(s,stranger)==bases.of(s,farther) and bases.of(s,stranger)~=bases.of(s,a),'unexpected bases')
  intel.impact(s,a,f.entity('radar','radar',300,0,f.player),100)
  local relays,ids={},{}
  for _,n in ipairs{a,b,c} do
    for _,v in ipairs(intel.propose(s,n,200,rules)) do
      if v.kind=='relay' then
        relays[#relays+1]=v
        ids[v.id]=true
      end
    end
  end
  local count=0
  for _ in pairs(ids) do count=count+1 end
  assert(#relays==3 and count==1,'members offered '..count..' different relays')
  assert(relays[1].nest==b and relays[1].receiver==stranger,'the relay did not link the closest pair of members')
  s.missions={[1]={base=bases.of(s,a).id,spec=relays[1]}}
  b.valid=false
  bases.remove(s,b.unit_number)
  for _,v in ipairs(intel.propose(s,a,210,rules)) do
    assert(v.kind~='relay','a relay the base already pursues was offered from another member')
  end
end

-- Migration: per-nest notebooks merge into their base in unit-number order.
do
  local function migrated()
    local f=fixture()
    local intel=require('field.intelligence')
    local bases=require('field.bases')
    local a=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
    local b=f.entity('unit-spawner','biter-spawner',20,0,f.enemy)
    local function card(id,x,seen) return {id=id,kind='radar',name='radar',position={x=x,y=0},seen=seen,risk=0,purpose_rank=1} end
    local function dated(prefix,from,to,seen)
      local list={}
      for i=to,from,-1 do list[#list+1]={id=prefix and prefix..i or i,seen=seen+i,position={x=i,y=0}} end
      return list
    end
    local old_a={cards={},defenses=dated(nil,1,70,0),visits=dated('v',1,8,0),radars={},alarms={},connections={},
      opening={seen=40,facility='old'},rising=true,pollution=3}
    local old_b={cards={},defenses=dated(nil,61,130,0),visits=dated('v',5,12,100),radars={},alarms={},connections={},
      opening={seen=90,facility='new'},approved={seen=80,target=7},pollution=9}
    for i=1,8 do old_a.cards[#old_a.cards+1]=card(100+i,40+i*10,50) end
    for i=1,8 do old_b.cards[#old_b.cards+1]=card(105+i,40+i*10+5,60) end
    -- The registry holds the later nest first; unit-number order still decides.
    local s={nests={{id=b.unit_number,nest=b,notebook=old_b},{id=a.unit_number,nest=a,notebook=old_a}},
      index={[b.unit_number]=1,[a.unit_number]=2}}
    intel.migrate(s)
    return s,bases,a,b
  end
  local s,bases,a,b=migrated()
  local base=bases.of(s,a)
  assert(base==bases.of(s,b) and base.anchor.x==0,'the lower unit number founds the base')
  assert(not s.nests[1].notebook and not s.nests[2].notebook,'per-nest notebooks remained')
  local book=base.book
  assert(#book.cards==12,'merged notebook kept '..#book.cards..' cards')
  local nearest={}
  for _,c in ipairs(book.cards) do nearest[c.id]=c end
  for id=101,112 do assert(nearest[id],'the best cards were not kept: missing '..id) end
  assert(not nearest[113] and nearest[106].seen==60 and nearest[106].position.x==55,'an older copy replaced a newer card')
  assert(#book.defenses==128 and book.defenses[1].id==130 and book.defenses[128].id==3,'the newest defense sightings were not kept')
  assert(#book.visits==12 and book.visits[1].id=='v12' and book.visits[12].id=='v1','the newest visits were not kept')
  assert(book.opening.facility=='new' and book.approved.target==7,'the newest single records were not kept')
  assert(s.nests[2].readings.rising and s.nests[2].readings.pollution==3 and s.nests[1].readings.pollution==9,
    'a nest lost its own readings')
  local snapshot={}
  for i,c in ipairs(book.cards) do snapshot[i]=c end
  require('field.intelligence').migrate(s)
  assert(bases.of(s,a)==base and base.book==book and #book.cards==12 and #book.defenses==128,'a second migration changed the base')
  for i,c in ipairs(book.cards) do assert(snapshot[i]==c,'a second migration reordered the cards') end
  local again=migrated()
  for i,c in ipairs(bases.of(again,again.nests[2].nest).book.cards) do
    assert(c.id==snapshot[i].id,'merge order is not deterministic')
  end
end
print('PASS nests share one notebook per bounded base, deliver at any member, raid together and migrate')
