-- All inputs are observations of paid members by one living witness. Only
-- casualty locations and substantial prior hits are retained, never a gun's
-- inferred position. The journal disappears when the operation ends.
local losses={}

function losses.observe(journal,witness,victim,position,tick,kind,amount,health,dead)
  local mixed,clustered=false,false
  local hits=journal.hits
  if dead then
    for i=#(hits or {}),1,-1 do
      local hit=hits[i]
      if tick-hit.tick>90 then break end
      if hit.victim==victim and hit.witness==witness and hit.kind~=kind then mixed=true;break end
    end
    local deaths=journal.nearby_deaths or {}
    journal.nearby_deaths=deaths
    for i=#deaths,1,-1 do
      local previous=deaths[i]
      if tick-previous.tick>20 then break end
      if previous.witness==witness and previous.victim~=victim and
          (previous.x-position.x)^2+(previous.y-position.y)^2<=6^2 then clustered=true;break end
    end
    if #deaths>=8 then table.remove(deaths,1) end
    deaths[#deaths+1]={witness=witness,victim=victim,tick=tick,x=position.x,y=position.y}
  elseif health and health>0 and amount>=health*.25 then
    if not hits then hits={};journal.hits=hits end
    if #hits>=8 then table.remove(hits,1) end
    hits[#hits+1]={witness=witness,victim=victim,tick=tick,kind=kind}
  end
  return mixed,clustered
end

return losses
