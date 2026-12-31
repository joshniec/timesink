"""Runs TimeSink in a stand-in for the game client. Needs: pip install lupa"""

from pathlib import Path

from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parent.parent

lua = LuaRuntime()
load = lua.eval("function(source, name) return assert(loadstring(source, '@' .. name)) end")
lua.globals().SOURCES = lua.table(
    Tracking=(ROOT / "Tracking.lua").read_text(encoding="utf-8"),
    Stats=(ROOT / "Stats.lua").read_text(encoding="utf-8"),
)
for name in ("client.lua", "scenarios.lua"):
    load((ROOT / "tests" / name).read_text(encoding="utf-8"), name)()
print("All scenarios passed.")
