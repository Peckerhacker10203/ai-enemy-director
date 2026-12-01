-- The host contract the specs hold the mod to (qa/lua/host_contract.lua) is
-- the host's: each question kind's menu is asked the question the host asks
-- for its prefix (spec 5.9.3; qa/HostChecks/Watchdog checks the host's
-- choice), and the host keeps as many questions open per role as the
-- contract says.
local contract=dofile('qa/lua/host_contract.lua')

-- The question texts, word for word those of host/DecisionQuestion.cs.
do
  local file=assert(io.open('host/DecisionQuestion.cs','rb'))
  local source=file:read('*a')
  file:close()
  local host={}
  for name,text in source:gmatch('internal const string (%w+) = "(.-)";') do host[name]=text end
  local asked={wave='Operation',mix='Composition',plan='Tactic',breach='Tactic'}
  for kind,text in pairs(contract.questions) do
    assert(asked[kind],'the contract lists a question for an unknown kind: '..kind)
    assert(host[asked[kind]]==text,kind..' menus: the host asks '..tostring(host[asked[kind]])..', not '..text)
  end
  for kind in pairs(asked) do assert(contract.questions[kind],'the contract lists no question for '..kind..' menus') end
end
print('PASS the contract lists the host\'s question for each question kind')

-- The questions the host keeps open per role, those of host/Bridge.cs.
do
  local file=assert(io.open('host/Bridge.cs','rb'))
  local source=file:read('*a')
  file:close()
  local tactic,operation=source:match('laneLimit = role switch { "tactic" => (%d+), "operation" => (%d+),')
  assert(tonumber(tactic)==contract.lanes.tactic and tonumber(operation)==contract.lanes.operation,
    'the host keeps '..tostring(operation)..' operation and '..tostring(tactic)..' tactic questions open')
end
print('PASS the contract lists the host\'s lane limits')

-- A question kind's menu offers only options of its kind: another kind's
-- option would change the host's question.
do
  local wave={{id='wave:901:go:nauvis/6,0',label='Attack the sector'},{id='wave:901:hold',label='Hold'}}
  contract(wave,'wave menu','wave')
  wave[3]={id='mix:3:shore',label='Shore'}
  assert(not pcall(contract,wave,'wave menu','wave'),'a wave menu offered a composition')
  contract(wave,'mixed menu')
end
print('PASS a question kind\'s menu offers only options of its kind')
