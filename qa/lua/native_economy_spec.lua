-- Factorio map settings sections are live proxies, including both range bounds.
local ok, pacing = pcall(require, 'campaign.native_economy')
assert(ok, 'native difficulty pacing is missing')
local cost = 'enemy_attack_pollution_consumption_modifier'
local fields = {pollution={enabled=true,[cost]=2,ageing=4},
  enemy_expansion={enabled=true,min_expansion_cooldown=100,max_expansion_cooldown=300,settler_group_min_size=10}}
local writes = 0
local map = setmetatable({}, {
  __index=function(_,k) return setmetatable({}, {
    __index=fields[k], __newindex=function(_,field,v)
      fields[k][field]=v
      if k=='enemy_expansion' then assert(fields[k].min_expansion_cooldown<=fields[k].max_expansion_cooldown) end
      writes=writes+1
    end}) end,
  __newindex=function() error('a live engine proxy cannot be written back as a Lua dictionary') end
})
local nauvis = {peaceful_mode=false,no_enemies_mode=false}
storage={}
game={surfaces={nauvis=nauvis},map_settings=map}
local options={enabled=true,recruitment='free-units',native_map_pacing=false,difficulty='hard'}
local function apply(difficulty)
  options.difficulty=difficulty
  pacing.sync(options)
end
local function check(c,lo,hi)
  assert(math.abs(fields.pollution[cost]-c)<1e-9)
  assert(fields.enemy_expansion.min_expansion_cooldown==lo and fields.enemy_expansion.max_expansion_cooldown==hi)
  assert(fields.pollution.ageing==4 and fields.enemy_expansion.settler_group_min_size==10)
end
apply('hard')
assert(writes==0)
options.native_map_pacing=true
apply('easy')
check(2.5,125,375)
local before=writes
apply('easy')
assert(writes==before,'reapplying compounded or rewrote preset')
apply('hard')
check(1.6,80,240)
apply('nightmare')
check(1.2,60,180)
apply('medium')
check(2,100,300)
apply('hard')
nauvis.peaceful_mode=true
apply('hard')
check(2,100,300)
nauvis.no_enemies_mode=true
nauvis.peaceful_mode=false
apply('nightmare')
check(2,100,300)
nauvis.no_enemies_mode=false
options.enabled=false
apply('nightmare')
check(2,100,300)
options.enabled=true
options.recruitment='none'
apply('nightmare')
check(2,100,300)
options.recruitment='free-units'
fields.enemy_expansion.enabled=false
apply('hard')
check(1.6,100,300)
fields.pollution.enabled=false
apply('nightmare')
check(2,100,300)
fields.enemy_expansion.enabled=true
fields.pollution.enabled=true
apply('hard')
fields.pollution[cost]=7
fields.enemy_expansion.min_expansion_cooldown=95
apply('nightmare')
-- Keep an external edit; release only the still-owned end of the timer range.
check(7,95,300)
apply('easy')
check(7,95,300)
nauvis.peaceful_mode=true
apply('hard')
nauvis.peaceful_mode=false
apply('hard')
check(7,95,300)
nauvis.no_enemies_mode=true
apply('hard')
nauvis.no_enemies_mode=false
apply('medium')
apply('nightmare')
check(7,95,300)
options.native_map_pacing=false
apply('medium')
check(7,95,300)
options.native_map_pacing=true
apply('nightmare')
check(4.2,57,180)
options.native_map_pacing=false
apply('nightmare')
check(7,95,300)
-- A conflict for only one subsystem leaves the other free to resume.
options.native_map_pacing=true
apply('hard')
fields.pollution[cost]=9
apply('medium')
check(9,95,300)
apply('hard')
check(9,76,240)
options.native_map_pacing=false
apply('hard')
check(9,95,300)
fields.pollution[cost]=7
-- A changed lower bound can exceed the original upper bound. Preserve the
-- externally chosen range when restoring its other half would invert it.
fields.enemy_expansion.min_expansion_cooldown=150
fields.enemy_expansion.max_expansion_cooldown=160
options.native_map_pacing=true
apply('easy')
fields.enemy_expansion.min_expansion_cooldown=195
options.native_map_pacing=false
apply('medium')
check(7,195,200)
-- The startup setting changes just the two base prototypes. Real engine
-- timings and independent startup/runtime switches are covered by the probe.
local spawners={['biter-spawner']={spawning_cooldown={360,120}},['spitter-spawner']={spawning_cooldown={480,100}},
  ['unrelated-spawner']={spawning_cooldown={600,100}}}
pacing.hatching(spawners,'map-default')
assert(spawners['biter-spawner'].spawning_cooldown[1]==360)
pacing.hatching(spawners,'nightmare')
assert(spawners['biter-spawner'].spawning_cooldown[1]==216 and spawners['biter-spawner'].spawning_cooldown[2]==72)
assert(spawners['spitter-spawner'].spawning_cooldown[1]==288 and spawners['spitter-spawner'].spawning_cooldown[2]==60)
assert(spawners['unrelated-spawner'].spawning_cooldown[1]==600)
print('PASS native settings preserve save baselines, external edits and prototype scope')
