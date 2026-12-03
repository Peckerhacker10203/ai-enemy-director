-- The released 0.11.21 host's contract on an operations menu
-- (host/Bridge.cs Id(), host/DecisionQuestion.cs): ids of [A-Za-z0-9-_.:/,]
-- and at most 96 bytes, at most eight options. The raid:, joint: and mass:
-- prefixes and the "Low-risk attack." label belonged to raids and joint
-- operations, which retired (spec 5.2.12): no option uses them.
--
-- The host chooses the model's question by the prefix of the options (spec
-- 5.9.3), so a question kind's menu offers only options of its kind and the
-- model is asked the kind's question below, word for word the host's
-- (host_contract_spec checks them against host/DecisionQuestion.cs). The
-- host keeps at most so many questions of a map open per role and drops the
-- rest unanswered (lanes; host_contract_spec checks them against
-- host/Bridge.cs).
--
-- The outcome note of a finished engagement (field/engagements.lua), which
-- the host keeps for after-action reviews (host/Brain/AfterAction.cs reads
-- "Repairs seen N"): these sentences in this order, then an escort's
-- statement when the engagement had one, within the 384 characters
-- bridge.record sends. The always-zero interception, detour and feint counts
-- left it with the raid tactics.
local OPERATION='Which funded colony operation should happen next? Compare observed approaches, likely damage, recruit costs, and reserves. Scout or hold when evidence is weak.'
local TACTIC='Which move should this group take now? Use the latest observed danger, reachable targets, and its current mission.'
local NOTE='^%l+ damage goal%. %d+ units committed, %d+ observed recruit deaths%. %d+ observed objective hits, %d+%.%d damage, '..
  '([%l ]+)%. End: [^.]+%. Objective [^.]+%. Last order [^.]+%. Repairs seen %d+%. Later effect unknown%.$'
local ESCORT=' Escort [^.]+%. %d+/%d+ home, %d+/%d+ wounded home, %d+ deaths%.$'

local contract={questions={
  wave=OPERATION,
  mix='Which mix should this base\'s next wave take? Use what its units saw at this front: turret types, walls, water and recent losses.',
  plan=TACTIC,
  breach=TACTIC,
},lanes={operation=16,tactic=32}}

function contract.note(note,where)
  assert(#note<=384,where..': the outcome note is cut before the host: '..note)
  local kill=(note:gsub(ESCORT,'')):match(NOTE)
  assert(kill,where..': the outcome note left the host contract: '..note)
  assert(kill=='lethal hit' or kill=='no confirmed kill',where..': the outcome note states no kill outcome: '..note)
end

-- Checks a menu; with a question kind, also that it offers only that kind's
-- options.
return setmetatable(contract,{__call=function(_,options,where,kind)
  assert(#options<=8,where..': more than eight options')
  for _,v in ipairs(options) do
    local id=v.id
    assert(#id<=96 and id:match('^[%w%-_.:/,]+$'),where..': option id outside the host filter: '..id)
    assert(not (id:find('^raid:') or id:find('^joint:') or id:find('^mass:')),where..': an option uses a retired raid prefix: '..id)
    assert(not (v.label or ''):find('Low-risk attack.',1,true),where..': a label claims a low-risk attack: '..id)
    assert(not kind or id:sub(1,#kind+1)==kind..':',where..': an option of another kind changes the host\'s question: '..id)
  end
end})
