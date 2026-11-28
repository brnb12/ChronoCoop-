#!/usr/bin/env python3
"""Minimal public WebSocket room relay for ChronoCoop.

Run locally: python online_server.py
Deploy as a persistent WebSocket-capable Python web service.
"""
from __future__ import annotations

import asyncio
import json
import os
import secrets
import string
import time
from dataclasses import dataclass, field
from typing import Any

import websockets

CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
MAX_MESSAGE = 4 * 1024 * 1024
MAX_ROOMS = 5000


def outbound_files(role: str) -> set[str]:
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
        # modo assistir
        f"spec_in_{role}.txt",
        f"spec_hello_{role}.txt",
        f"spec_state_{role}.bin",
        f"spec_ack_{role}.txt",
        # The responder writes the acknowledgement named for the requester.
        f"joint_ack_{peer}.txt",
    }


@dataclass
class Room:
    code: str
    created_at: float = field(default_factory=time.time)
    players: dict[str, Any] = field(default_factory=dict)
    ready: set[str] = field(default_factory=set)
    started: bool = False


rooms: dict[str, Room] = {}
rooms_lock = asyncio.Lock()


def make_code() -> str:
    return "".join(secrets.choice(CODE_ALPHABET) for _ in range(6))


async def send_json(ws: Any, payload: dict[str, Any]) -> None:
    await ws.send(json.dumps(payload, separators=(",", ":")))


async def handler(ws: Any) -> None:
    role = None
    code = None
    room = None
    try:
        raw = await asyncio.wait_for(ws.recv(), timeout=15)
        hello = json.loads(raw)
        action = hello.get("type")

        async with rooms_lock:
            if action == "create":
                if len(rooms) >= MAX_ROOMS:
                    await send_json(ws, {"type": "error", "message": "Servidor cheio."})
                    return
                code = make_code()
                while code in rooms:
                    code = make_code()
                room = Room(code=code, players={"p1": ws})
                rooms[code] = room
                role = "p1"
                await send_json(ws, {"type": "created", "code": code, "role": role})
            elif action == "join":
                code = str(hello.get("code", "")).strip().upper()
                room = rooms.get(code)
                if not room:
                    await send_json(ws, {"type": "error", "message": "Sala não encontrada ou encerrada."})
                    return
                if "p2" in room.players:
                    await send_json(ws, {"type": "error", "message": "Essa sala já está completa."})
                    return
                room.players["p2"] = ws
                role = "p2"
                await send_json(ws, {"type": "joined", "code": code, "role": role})
                await send_json(room.players["p1"], {"type": "peer_joined"})
            else:
                await send_json(ws, {"type": "error", "message": "Primeira mensagem inválida."})
                return

        async for raw in ws:
            if len(raw) > MAX_MESSAGE:
                await send_json(ws, {"type": "error", "message": "Mensagem muito grande."})
                continue
            try:
                msg = json.loads(raw)
            except (TypeError, json.JSONDecodeError):
                continue
            if not isinstance(msg, dict):
                continue

            peer_role = "p2" if role == "p1" else "p1"
            peer = room.players.get(peer_role) if room else None
            kind = msg.get("type")
            if kind == "ready":
                async with rooms_lock:
                    if room is not None and rooms.get(room.code) is room:
                        room.ready.add(role)
                        if (not room.started and "p1" in room.players and "p2" in room.players
                                and room.ready.issuperset({"p1", "p2"})):
                            room.started = True
                            await send_json(room.players["p1"], {"type": "start"})
                            await send_json(room.players["p2"], {"type": "start"})
            elif kind == "file" and peer and room is not None and room.started:
                name = msg.get("name")
                data = msg.get("data")
                if name not in outbound_files(role):
                    continue
                if not isinstance(data, str) or len(data) > MAX_MESSAGE:
                    continue
                await send_json(peer, {"type": "file", "name": name, "data": data})

    except (asyncio.TimeoutError, websockets.ConnectionClosed, json.JSONDecodeError):
        pass
    finally:
        if room is not None and role is not None:
            async with rooms_lock:
                if room.players.get(role) is ws:
                    room.players.pop(role, None)
                room.ready.discard(role)
                peer_role = "p2" if role == "p1" else "p1"
                peer = room.players.get(peer_role)
                if rooms.get(room.code) is room:
                    rooms.pop(room.code, None)
                if peer:
                    try:
                        await send_json(peer, {"type": "peer_left"})
                        await peer.close(code=1001, reason="A sala foi encerrada")
                    except websockets.ConnectionClosed:
                        pass


async def main() -> None:
    port = int(os.environ.get("PORT", "8765"))
    async with websockets.serve(
        handler,
        "0.0.0.0",
        port,
        max_size=MAX_MESSAGE,
        ping_interval=20,
        ping_timeout=20,
        close_timeout=5,
    ):
        print(f"ChronoCoop relay listening on 0.0.0.0:{port}", flush=True)
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
