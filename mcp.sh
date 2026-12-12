#!/bin/zsh
# MCP-server (stdio) för Claude mot Skanna-motorn: chatt, frågor med måttmarkering och byggen per projekt.
# Koppla in: claude mcp add -s user skanna -- ~/git/worldforge/local/skanna-v2/mcp.sh   (se AGENT.md, "MCP")
# Logiken ligger i motor/mcp.py → motorns HTTP-API (motor/server.py). Filprotokollet (meddela.py/bevaka.sh) fungerar parallellt.
HEM="$(cd "$(dirname "$0")" && pwd)"
PY="$HEM/.venv/bin/python"
[[ -x "$PY" ]] || PY="$(command -v python3)"
export SKANNA_HEM="$HEM" PYTHONPATH="$HEM${PYTHONPATH:+:$PYTHONPATH}" PYTHONUTF8=1
exec "$PY" -m motor.mcp "$@"
