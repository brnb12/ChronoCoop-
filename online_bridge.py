#!/usr/bin/env python3
"""Encaminha os arquivos locais do ChronoCoop por uma sala WebSocket."""
from __future__ import annotations

import argparse
import asyncio
import base64
import json
import os
import sys
import time
from pathlib import Path

import websockets

MAX_FILE_BYTES = 2 * 1024 * 1024
POLL_SECONDS = 0.012


def files_for(role: str) -> set[str]:
    peer = "p2" if role == "p1" else "p1"
    return {
        f"state_{role}.txt",
        f"state_{role}_npc.txt",
        f"state_w_{role}.txt",
        f"state_w_{role}_birds.txt",
        f"chat_{role}.txt",
        f"lock_{role}.txt",
        f"gate_{role}.txt",
        f"joint_req_{role}.txt",
        f"joint_state_{role}.bin",
        f"joint_ack_{peer}.txt",
        # modo assistir (P1 grava, P2 confirma)
        f"spec_in_{role}.txt",
        f"spec_hello_{role}.txt",
        f"spec_state_{role}.bin",
        f"spec_ack_{role}.txt",
    }


def inbound_files(role: str) -> set[str]:
    peer = "p2" if role == "p1" else "p1"
    names = files_for(peer)
    names.add(f"joint_ack_{role}.txt")
    return names


def write_atomic(path: Path, data: bytes) -> None:
    """Troca o arquivo de uma vez. No Windows, os.replace falha (PermissionError) quando o
    Mesen está com o arquivo aberto naquele instante: tenta de novo e, se continuar
    falhando, grava direto (o Lua confere o fim "|END" / o tamanho antes de usar)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".incoming.tmp")
    temp.write_bytes(data)
    for _ in range(40):
        try:
            os.replace(temp, path)
            return
        except PermissionError:
            time.sleep(0.002)
    try:
        path.write_bytes(data)
    finally:
        try:
            temp.unlink()
        except OSError:
            pass


def stable_payload(path: Path, is_text: bool) -> bytes | None:
    try:
        before = path.stat()
        if before.st_size > MAX_FILE_BYTES:
            return None
        data = path.read_bytes()
        after = path.stat()
        if before.st_size != after.st_size or before.st_mtime_ns != after.st_mtime_ns:
            return None
        if is_text and data and not data.rstrip().endswith(b"|END"):
            return None
        return data
    except (FileNotFoundError, PermissionError, OSError):
        return None


async def run(args: argparse.Namespace) -> int:
    role = "p1" if args.mode == "create" else "p2"
    run_dir = Path(args.directory).resolve()
    run_dir.mkdir(parents=True, exist_ok=True)
    code_file = Path(args.code_file).resolve() if args.code_file else None
    start_file = Path(args.start_file).resolve()
    status_file = run_dir / "online_status.txt"
    last_sent: dict[str, bytes] = {}
    send_lock = asyncio.Lock()
    watcher: asyncio.Task | None = None

    async with websockets.connect(
        args.server.rstrip("/"),
        max_size=4 * 1024 * 1024,
        open_timeout=90,  # Render gratis: o primeiro acesso acorda o servidor
        ping_interval=20,
        ping_timeout=20,
        close_timeout=5,
    ) as ws:
        hello = {"type": "create"} if args.mode == "create" else {
            "type": "join", "code": args.code
        }
        await ws.send(json.dumps(hello))
        first = json.loads(await asyncio.wait_for(ws.recv(), timeout=30))
        if first.get("type") == "error":
            raise RuntimeError(first.get("message", "Falha na sala."))
        expected = "created" if args.mode == "create" else "joined"
        if first.get("type") != expected:
            raise RuntimeError("Resposta inesperada do servidor.")

        room_code = str(first.get("code", ""))
        if args.mode == "create":
            if not code_file:
                raise RuntimeError("Arquivo para salvar o código da sala não foi informado.")
            code_file.parent.mkdir(parents=True, exist_ok=True)
            code_file.write_text(room_code, encoding="ascii")
            write_atomic(status_file, b"waiting")
        else:
            write_atomic(status_file, b"joining")

        async def send_json(payload: dict) -> None:
            async with send_lock:
                await ws.send(json.dumps(payload, separators=(",", ":")))

        async def watch_outgoing() -> None:
            for name in files_for(role):
                (run_dir / name).parent.mkdir(parents=True, exist_ok=True)
            while True:
                for name in files_for(role):
                    path = run_dir / name
                    data = stable_payload(path, not name.endswith(".bin"))
                    if data is None or last_sent.get(name) == data:
                        continue
                    last_sent[name] = data
                    await send_json({
                        "type": "file",
                        "name": name,
                        "data": base64.b64encode(data).decode("ascii"),
                    })
                await asyncio.sleep(POLL_SECONDS)

        # A sala só libera os dois launchers depois que ambos confirmam presença.
        await send_json({"type": "ready"})

        try:
            async for raw in ws:
                try:
                    msg = json.loads(raw)
                except (TypeError, json.JSONDecodeError):
                    continue
                if not isinstance(msg, dict):
                    continue

                kind = msg.get("type")
                if kind == "start":
                    write_atomic(status_file, b"connected")
                    write_atomic(start_file, b"start")
                    if watcher is None:
                        watcher = asyncio.create_task(watch_outgoing())
                elif kind == "file":
                    name = msg.get("name")
                    if name not in inbound_files(role):
                        continue
                    try:
                        data = base64.b64decode(msg.get("data", ""), validate=True)
                    except Exception:
                        continue
                    if len(data) > MAX_FILE_BYTES:
                        continue
                    is_text = not name.endswith(".bin")
                    if is_text and data and not data.rstrip().endswith(b"|END"):
                        continue
                    try:
                        write_atomic(run_dir / name, data)
                    except OSError as exc:  # um arquivo que falhou não pode derrubar a ponte
                        print(f"Bridge: não consegui gravar {name}: {exc}", file=sys.stderr, flush=True)
                elif kind == "peer_left":
                    write_atomic(status_file, b"disconnected")
                    raise RuntimeError("O outro jogador saiu da sala.")
                elif kind == "error":
                    raise RuntimeError(str(msg.get("message", "Erro no servidor.")))
        finally:
            if watcher is not None:
                watcher.cancel()
                await asyncio.gather(watcher, return_exceptions=True)

    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Bridge online do ChronoCoop")
    parser.add_argument("--server", required=True, help="URL WebSocket (wss://)")
    parser.add_argument("--mode", choices=["create", "join"], required=True)
    parser.add_argument("--code", default="", help="Código da sala para P2")
    parser.add_argument("--directory", required=True, help="Pasta local coop_run")
    parser.add_argument("--code-file", help="Arquivo de saída do código para P1")
    parser.add_argument("--start-file", required=True, help="Sinal de início para o launcher")
    args = parser.parse_args()
    if args.mode == "join" and not args.code.strip():
        parser.error("--code é obrigatório no modo join")
    try:
        return asyncio.run(run(args))
    except KeyboardInterrupt:
        return 130
    except Exception as exc:
        print(f"Bridge: {exc}", file=sys.stderr, flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
