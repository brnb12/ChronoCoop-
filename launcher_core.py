"""Funções de preparação do script Lua para cada cliente ChronoCoop."""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUN_DIR = HERE / "coop_run"
LUA_SOURCE = HERE / "ct_coop.lua"


def ascii_path(path: Path) -> Path:
    """Usa caminho 8.3 no Windows quando disponível (Lua do Mesen + acentos)."""
    path = Path(path)
    if sys.platform != "win32":
        return path
    try:
        import ctypes

        buffer = ctypes.create_unicode_buffer(1024)
        result = ctypes.windll.kernel32.GetShortPathNameW(str(path), buffer, 1024)
        if result:
            return Path(buffer.value)
    except Exception:
        pass
    return path


def write_script(role: str, config: dict, run_dir: Path | None = None) -> Path:
    if role not in {"p1", "p2"}:
        raise ValueError("O papel precisa ser p1 ou p2.")
    if not LUA_SOURCE.is_file():
        raise FileNotFoundError(f"Script Lua não encontrado: {LUA_SOURCE}")

    run_dir = Path(run_dir) if run_dir else RUN_DIR
    run_dir.mkdir(parents=True, exist_ok=True)
    lua_run_dir = ascii_path(run_dir)
    near_tiles = int(config.get("near_tiles", 5))
    joint_battle = config.get("joint_battle", True) is not False
    spectate = config.get("spectate", True) is not False
    header = (
        f'COOP_ROLE = "{role}"\n'
        f'COOP_DIR = "{str(lua_run_dir).replace(chr(92), "/")}"\n'
        f"COOP_NEAR_TILES = {near_tiles}\n"
        f"COOP_JOINT = {'true' if joint_battle else 'false'}\n"
        f"COOP_SPECTATE = {'true' if spectate else 'false'}\n\n"
    )
    script_path = run_dir / f"{role}.lua"
    script_path.write_text(header + LUA_SOURCE.read_text(encoding="utf-8"), encoding="utf-8")
    return script_path
