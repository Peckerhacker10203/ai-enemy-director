-- The released 0.11.21 host's contract on an operations menu
-- (host/Bridge.cs Id(), host/DecisionQuestion.cs): ids of [A-Za-z0-9-_.:/,]
-- and at most 96 bytes, at most eight options. The raid:, joint: and mass:
-- prefixes and the "Low-risk attack." label belonged to raids and joint
-- operations, which retired (spec 5.2.12): no option uses them.
return function(options,where)
  assert(#options<=8,where..': more than eight options')
  for _,v in ipairs(options) do
    local id=v.id
    assert(#id<=96 and id:match('^[%w%-_.:/,]+$'),where..': option id outside the host filter: '..id)
    assert(not (id:find('^raid:') or id:find('^joint:') or id:find('^mass:')),where..': an option uses a retired raid prefix: '..id)
    assert(not (v.label or ''):find('Low-risk attack.',1,true),where..': a label claims a low-risk attack: '..id)
  end
end
