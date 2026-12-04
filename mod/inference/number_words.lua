-- The words the questions put beside their numbers (spec 5.9.3): the model compares words
-- better than numbers.
local words={}

-- The word of the first step, {highest number, word}, that holds n.
local function word(steps,n)
  for _,step in ipairs(steps) do
    if n<=step[1] then return step[2] end
  end
end

local TURRETS={{0,'none'},{2,'few'},{5,'some'},{11,'many'},{math.huge,'very many'}}
function words.turrets(n) return word(TURRETS,n) end

local LOSSES={{0,'none'},{5,'few'},{15,'some'},{30,'many'},{math.huge,'very many'}}
function words.losses(n) return word(LOSSES,n) end

local SLOTS={{10,'small wave'},{24,'medium wave'},{math.huge,'large wave'}}
function words.slots(n) return word(SLOTS,n) end

local SECONDS={{20,'short'},{60,'medium'},{math.huge,'long'}}
function words.seconds(n) return word(SECONDS,n) end

-- The part of the whole.
function words.share(part,whole)
  if part<=0 then return 'none' end
  return part>=.9*whole and 'nearly all' or part>=.6*whole and 'most' or part>=.5*whole and 'half' or 'a few'
end

return words
