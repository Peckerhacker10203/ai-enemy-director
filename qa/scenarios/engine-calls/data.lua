-- A target that only counts its damage: it has no resistance and never dies.
local dummy=table.deepcopy(data.raw.unit['small-biter'])
dummy.name='qa-dummy'
dummy.max_health=1e7
dummy.healing_per_tick=0
dummy.resistances=nil
-- A turret of another mod with its own ammunition.
local turret=table.deepcopy(data.raw['electric-turret']['laser-turret'])
turret.name='qa-own-turret'
turret.next_upgrade=nil
data:extend{dummy,turret}
