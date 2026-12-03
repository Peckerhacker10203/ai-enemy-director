-- Emulates only Factorio services. Multiplayer indices and the targeted UDP
-- side effects follow Factorio's documented LuaHelpers routing contract.
package.path=module_dir..'/?.lua;'..package.path
local callbacks,nths,command_handlers={},{},{}
storage={}
defines={events=setmetatable({}, {__index=function(_,k) return k end})}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script={active_mods={base=engine_version},on_event=function(e,f) for _,k in ipairs(type(e)=='table' and e or {e}) do callbacks[k]=f end end,
  on_init=function(f) initialize=f end,on_configuration_changed=function(f) reconfigure=f end,
  on_nth_tick=function(n,f) nths[n]=f end}
commands={add_command=function(name,_,f) command_handlers[name]=f end}
local player={index=1,admin=true,valid=true,gui={screen=gui_fixture(nil,{},1)}}
local guest={index=2,admin=true,valid=true,gui={screen=gui_fixture(nil,{},2)}}
package.preload['mod-gui']=function() return {get_button_flow=function() return {enemy_director_open=true} end} end
settings={global={}}
data={extend=function(_,rows) for _,r in ipairs(rows) do settings.global[r.name]={value=r.default_value} end end}
dofile(module_dir..'/settings.lua')
game={tick=0,map_settings={unit_group={min_group_radius=5,max_group_radius=30}},connected_players={player},get_player=function(i) return i==1 and player or guest end,
  is_multiplayer=function() return multiplayer==true end,surfaces={}}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
local interface
remote={add_interface=function(_,functions) interface=functions end}
local function routes(i)
  if i==nil then return true end
  return is_server and ((multiplayer and i==0) or (not multiplayer and i==1)) or
    (not is_server and i==2)
end
helpers={table_to_json=to_json,json_to_table=from_json,
  send_udp=function(port,body,index) if routes(index) then physical_send(port,body) end end,
  recv_udp=function(index) if routes(index) then physical_recv(index) end end,
  create_profiler=function() return {stop=function() end} end}
-- The log is the machine's own; its times differ between machines.
phase_lines=0
log=function() phase_lines=phase_lines+1 end
dofile(module_dir..'/control.lua')
function advance(t)
  for i=game.tick+1,t do game.tick=i callbacks.on_tick{tick=i}
    for n,f in pairs(nths) do if i%n==0 then f{tick=i} end end
  end
end
function deliver(data,source,port)
  callbacks.on_udp_packet_received{payload=data,source_port=port or 61344,player_index=source,tick=game.tick}
end
function console_input(data,index)
  command_handlers['enemy-director-input']{parameter=data,player_index=index,tick=game.tick}
end
function join()
  game.connected_players={player,guest}
  callbacks.on_player_joined_game{player_index=2,tick=game.tick}
end
function convert_to_multiplayer() multiplayer=true callbacks.on_multiplayer_init{} end
function observe()
  require('inference.map_session').request('tactic','7',3,game.tick,75,'Contact',{{id='hold',label='Hold'}},'nauvis/0,0')
end
function profile_phases(enabled) interface.profile_phases(enabled) end
function take() return require('inference.map_session').take('tactic','7',game.tick) end
function foreign_edit()
  for k,v in pairs{['fed-brain-profile']='permitted',['fed-host-port']=65300} do
    settings.global[k]={value=v}
    callbacks.on_runtime_mod_setting_changed{setting=k,player_index=2,tick=game.tick}
  end
end
function edit_profile(admin,name)
  guest.admin=admin
  settings.global['fed-brain-profile']={value=name}
  callbacks.on_runtime_mod_setting_changed{setting='fed-brain-profile',player_index=2,tick=game.tick}
end
function server_profile()
  command_handlers['enemy-director-profile']{name='enemy-director-profile',parameter='permitted',tick=game.tick}
  callbacks.on_runtime_mod_setting_changed{setting='fed-brain-profile',tick=game.tick}
end
