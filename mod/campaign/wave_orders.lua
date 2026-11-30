-- Turns a wave step into one engine command. A step is
-- {type="go_to"|"attack_area"|"attack"|"stop"|"compound", destination=,
-- radius=, target=, distraction=, ticks=, commands=}: distraction names a
-- defines.distraction ("none", "by_enemy", "by_damage", "by_anything"), ticks
-- is a stop's ticks_to_wait, and a compound step lists its steps in commands
-- and runs them as one return_last command.
local orders={}

local COMMANDS={go_to='go_to_location',attack_area='attack_area',attack='attack',stop='stop',compound='compound'}

local function command(step)
  local c={type=defines.command[COMMANDS[step.type]],distraction=step.distraction and defines.distraction[step.distraction]}
  if step.type=='compound' then
    c.structure_type=defines.compound_command.return_last
    c.commands={}
    for i,sub in ipairs(step.commands) do c.commands[i]=command(sub) end
  elseif step.type=='stop' then c.ticks_to_wait=step.ticks
  elseif step.type=='attack' then c.target=step.target
  else c.destination,c.radius=step.destination,step.radius end
  return c
end

-- One set_command per step; the wave's order clock starts at the tick.
function orders.issue(wave,step,tick)
  wave.group.set_command(command(step))
  wave.order_tick=tick
end

return orders
