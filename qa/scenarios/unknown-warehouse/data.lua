-- This prototype exists only in the isolated scenario. Production has no rule for its name.
local warehouse = table.deepcopy(data.raw.container['steel-chest'])
warehouse.name = 'unfamiliar-depot-qa'
warehouse.inventory_size = 96
warehouse.max_health = 5000
data:extend{warehouse}
