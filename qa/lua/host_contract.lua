-- The released 0.11.21 host's contract on an operations menu
-- (host/Bridge.cs Id(), host/DecisionQuestion.cs): ids of [A-Za-z0-9-_.:/,]
-- and at most 96 bytes, at most eight options. The raid:, joint: and mass:
-- prefixes and the "Low-risk attack." label belonged to raids and joint
-- operations, which retired (spec 5.2.12): no option uses them.
--
-- The host chooses the model's question (spec 5.9.3): every tactic request is
-- the battle question, an operation menu of mix: options the mix question and
-- any other the wave question. So an operation menu offers only options of its
-- kind, and the model is asked the kind's question below, word for word the
-- host's (host_contract_spec checks them against host/DecisionQuestion.cs). The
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
local NOTE='^%l+ damage goal%. %d+ units committed, %d+ observed recruit deaths%. %d+ observed objective hits, %d+%.%d damage, '..
  '([%l ]+)%. End: [^.]+%. Objective [^.]+%. Last order [^.]+%. Repairs seen %d+%. Later effect unknown%.$'
local ESCORT=' Escort [^.]+%. %d+/%d+ home, %d+/%d+ wounded home, %d+ deaths%.$'

local contract={questions={
  wave='Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.',
  mix='Which mix beats the seen defense? Lasers call for laser-resistant units, flamethrowers for fire-resistant units, a line of gun turrets for tanks and artillery, water for spitters and artillery, an undefended front for a flood.',
  battle='Which order should this group take now? Return or escort the wounded home when most of the group is dead or badly hurt. Wait outside when fire burns and most of the group is fit to fight. Protect the nest when most of the group is fit to fight and no fire burns.',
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
