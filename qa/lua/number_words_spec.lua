-- The words a question puts beside its numbers (spec 5.9.3): each step of each scale at its
-- edges.
package.path='mod/?.lua;'..package.path
local words=require('inference.number_words')

local function steps(scale,cases)
  for _,case in ipairs(cases) do
    local got=words[scale](table.unpack(case,1,#case-1))
    assert(got==case[#case],scale..' '..case[1]..': expected '..case[#case]..', got '..tostring(got))
  end
end
steps('turrets',{{0,'none'},{1,'few'},{2,'few'},{3,'some'},{5,'some'},{6,'many'},{11,'many'},{12,'very many'},{400,'very many'}})
steps('losses',{{0,'none'},{1,'few'},{5,'few'},{6,'some'},{15,'some'},{16,'many'},{30,'many'},{31,'very many'}})
steps('slots',{{1,'small wave'},{10,'small wave'},{11,'medium wave'},{24,'medium wave'},{25,'large wave'}})
steps('seconds',{{0,'short'},{20,'short'},{21,'medium'},{60,'medium'},{61,'long'}})
steps('share',{{0,0,'none'},{0,4,'none'},{1,4,'a few'},{2,4,'half'},{3,5,'most'},{8,9,'most'},{9,10,'nearly all'},{3,3,'nearly all'}})
print('PASS each number has the word of its step')
