-- Reconnaissance parties carry reports home. Defense and colony jobs are
-- fronts; every attack is a commanded wave.
local kinds={}

local recon={scout=true,trail=true,escort=true,relay=true,search=true,probe=true,survey=true}

function kinds.is_recon(kind)
  return recon[kind]==true
end

-- A trail and an escorted trail walk cautious legs behind a stocked scout.
function kinds.follows_trail(kind)
  return kind=='trail' or kind=='escort'
end

return kinds
