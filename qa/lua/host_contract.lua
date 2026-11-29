-- The released 0.11.21 host's contract on a Phase 1 operations menu
-- (host/Bridge.cs Id(), host/DecisionQuestion.cs): ids of [A-Za-z0-9-_.:/,]
-- and at most 96 bytes, raid:, joint: and mass: only for raids and joint
-- operations, "Low-risk attack." only in raid labels, at most eight options.
return function(options,where)
  assert(#options<=8,where..': more than eight options')
  for _,v in ipairs(options) do
    local id=v.id
    assert(#id<=96 and id:match('^[%w%-_.:/,]+$'),where..': option id outside the host filter: '..id)
    local reserved=id:find('^raid:') or id:find('^joint:') or id:find('^mass:')
    assert(not reserved or v.kind=='objective' or v.kind=='joint',where..': a new option uses a raid prefix: '..id)
    if v.kind~='objective' then
      assert(not (v.label or ''):find('Low-risk attack.',1,true),where..': a non-raid label claims a low-risk attack: '..id)
    end
  end
end
