"""Exercise the production Lua 5.2 modules in independent game fixtures."""
from pathlib import Path
import os
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "out/lua-python"))
from lupa.lua52 import LuaRuntime

os.chdir(root)
for suite in ("control", "objectives", "recruitment_flow", "compat_rules", "enemy_families", "composition", "mission", "respite", "front_watch", "intelligence", "scout_transit", "battle", "tactical_priors", "colonies", "strategy_brief",
              "wave_economy", "native_economy", "defense_profile", "brood", "compat_brood", "directives", "planner_brood", "mass_fronts",
              "liquid_wait", "mobilization", "distant_front", "gameplay_versions", "turret_reaction", "target_choice", "purpose", "foot_search", "funnel", "recon_ledger", "menu_pools", "scent_origin",
              "sightings", "scout_unit", "arrival", "command_retry", "deadlines", "bases", "leads", "nest_registry",
              "scout_stock", "trail", "perimeter", "lost_routes", "migration_011", "open_ground", "assault"):
    path = root / "qa/lua" / (suite + "_spec.lua")
    lua = LuaRuntime()
    lua.execute("package.path='mod/?.lua;'..package.path; script={active_mods={base='2.1.25'}}")
    lua.execute(path.read_text(encoding="utf-8"), name=str(path))
    print(f"PASS {path.name}", flush=True)
