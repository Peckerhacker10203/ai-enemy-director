"""Exercise the production Lua 5.2 modules in independent game fixtures."""
from pathlib import Path
import os
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "out/lua-python"))
from lupa.lua52 import LuaRuntime

os.chdir(root)
for path in sorted(Path("qa/lua").glob("*_spec.lua")):
    lua = LuaRuntime()
    lua.execute("package.path='mod/?.lua;'..package.path; script={active_mods={base='2.1.25'}}")
    lua.execute(path.read_text(encoding="utf-8"), name=str(path))
    print(f"PASS {path.name}", flush=True)

# The role colors stay distinct (design 5.4.2), checked after the specs.
sys.path.insert(0, str(root / "qa"))
import role_palette
sys.exit(role_palette.main([]))
