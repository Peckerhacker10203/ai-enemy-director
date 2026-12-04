-- The released 0.11.21 host's contract on an operations menu
-- (host/Bridge.cs Id(), host/DecisionQuestion.cs): ids of [A-Za-z0-9-_.:/,]
-- and at most 96 bytes, at most eight options. The raid:, joint: and mass:
-- prefixes and the "Low-risk attack." label belonged to raids and joint
-- operations, which retired (spec 5.2.12): no option uses them.
--
-- The host chooses the model's question (spec 5.9.3): every tactic request is
-- the battle question and every operation request the wave question, so an
-- operation menu offers only wave options. The questions below are word for word
-- the host's (host_contract_spec checks them against host/DecisionQuestion.cs). The
-- host keeps at most so many questions of a map open per role and drops the
-- rest unanswered (lanes; host_contract_spec checks them against
-- host/Bridge.cs).

local contract={questions={
  wave='Which target should this wave attack now, or should it wait? Prefer few turrets and few losses. Wait only when the wave is too small for the defense.',
  battle='Which order should this group take now? Return or escort the wounded home when most of the group is dead or badly hurt. Wait outside when fire burns and most of the group is fit to fight. Protect the nest when most of the group is fit to fight and no fire burns.',
},lanes={operation=16,tactic=32}}

-- Checks a menu; with a question kind, also that it offers only that kind's
-- options.
return setmetatable(contract,{__call=function(_,options,where,kind)
  assert(#options<=8,where..': more than eight options')
  for _,v in ipairs(options) do
    local id=v.id
    assert(#id<=96 and id:match('^[%w%-_.:/,]+$'),where..': option id outside the host filter: '..id)
    assert(not (id:find('^raid:') or id:find('^joint:') or id:find('^mass:')),where..': an option uses a retired raid prefix: '..id)
    assert(not (v.label or ''):find('Low-risk attack.',1,true),where..': a label claims a low-risk attack: '..id)
    assert(not kind or id:sub(1,#kind+1)==kind..':',where..': an option is not of the kind the host asks about: '..id)
  end
end})
