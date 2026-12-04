-- The words the questions put beside their numbers (spec 5.9.3): the model compares words
-- better than numbers. Each scale is {highest number of the step, word}.
local words={}

local scales={
  turrets={{0,'none'},{2,'few'},{5,'some'},{11,'many'},{math.huge,'very many'}},
  losses={{0,'none'},{5,'few'},{15,'some'},{30,'many'},{math.huge,'very many'}},
  slots={{10,'small wave'},{24,'medium wave'},{math.huge,'large wave'}},
  seconds={{20,'short'},{60,'medium'},{math.huge,'long'}},
}
for name,steps in pairs(scales) do
  words[name]=function(n)
    for _,step in ipairs(steps) do
      if n<=step[1] then return step[2] end
    end
  end
end

-- The part of the whole.
function words.share(part,whole)
  if part<=0 then return 'none' end
  return part>=.9*whole and 'nearly all' or part>=.6*whole and 'most' or part>=.5*whole and 'half' or 'a few'
end

return words
