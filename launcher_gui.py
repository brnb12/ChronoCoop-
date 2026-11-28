#!/usr/bin/env python3
"""Interface minimalista do ChronoCoop Online (Tkinter, sem dependencias extras)."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import tkinter as tk
from pathlib import Path
from tkinter import filedialog, messagebox, ttk

HERE = Path(__file__).resolve().parent


def _user_config_path() -> Path:
    """Guarda preferências fora da pasta do programa, que pode ser somente leitura."""
    if os.name == "nt":
        base = os.environ.get("APPDATA") or os.environ.get("LOCALAPPDATA")
        if base:
            return Path(base) / "ChronoCoop" / "coop_config.json"
    base = os.environ.get("XDG_CONFIG_HOME")
    if base:
        return Path(base) / "ChronoCoop" / "coop_config.json"
    return Path.home() / ".config" / "ChronoCoop" / "coop_config.json"


CONFIG = _user_config_path()
LEGACY_CONFIG = HERE / "coop_config.json"
RUN_DIR = HERE / "coop_run"  # base; cada jogador usa uma subpasta (p1 / p2)
BRIDGE = HERE / "online_bridge.py"

BG = "#111318"
PANEL = "#191d24"
PANEL_HOVER = "#242a34"
TEXT = "#f1f3f5"
MUTED = "#929ba8"
ACCENT = "#d9a441"
GREEN = "#78b98b"


def _hidden_console_kwargs():
    if os.name == "nt":
        return {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0)}
    return {}


class ChronoCoopApp:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("ChronoCoop")
        self.root.configure(bg=BG)
        self.root.resizable(False, False)
        self.root.geometry("450x390")
        self.root.protocol("WM_DELETE_WINDOW", self.on_close)

        self.cfg = self._read_config()
        self.run_dir: Path = RUN_DIR / "p1"  # definido de verdade em _start_online
        self.bridge: subprocess.Popen | None = None
        self.game: subprocess.Popen | None = None
        self.bridge_log = None
        self.code_marker: Path | None = None
        self.start_marker: Path | None = None
        self.code_shown = False
        self.mode: str | None = None
        self.deadline = 0.0
        self.starting = False
        self.active = False
        self.code_var = tk.StringVar()
        self.status_var = tk.StringVar(value="")

        self.style = ttk.Style()
        self.style.theme_use("clam")
        self.style.configure("TEntry", fieldbackground="#252b35", foreground=TEXT,
                             insertcolor=TEXT, bordercolor="#39414d", padding=10)

        self._build_home()
        self.root.after(400, self._check_processes)

    def _read_config(self) -> dict:
        # Prioriza o arquivo do perfil do usuário. Também importa a configuração
        # antiga que algumas versões guardavam ao lado do launcher.
        for config_path in (CONFIG, LEGACY_CONFIG):
            try:
                data = json.loads(config_path.read_text(encoding="utf-8"))
                if not isinstance(data, dict):
                    continue
                if "rom" not in data:
                    data["rom"] = data.get("rom_p1", "")
                data.setdefault("mesen", "")
                data.setdefault("server_url", "")
                data.pop("rom_p1", None)
                data.pop("rom_p2", None)
                return {key: str(data.get(key, "") or "")
                        for key in ("mesen", "rom", "server_url")}
            except (OSError, json.JSONDecodeError):
                continue
        return {"mesen": "", "rom": "", "server_url": ""}

    def _save_config(self):
        """Salva de forma atômica no perfil do usuário, sem depender da pasta do ZIP."""
        CONFIG.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(self.cfg, indent=2, ensure_ascii=False)
        temp_path = None
        try:
            with tempfile.NamedTemporaryFile(
                "w", encoding="utf-8", newline="\n",
                dir=CONFIG.parent, prefix="coop_config_", suffix=".tmp", delete=False
            ) as temp_file:
                temp_file.write(payload)
                temp_file.flush()
                os.fsync(temp_file.fileno())
                temp_path = Path(temp_file.name)
            os.replace(temp_path, CONFIG)
        finally:
            if temp_path is not None and temp_path.exists():
                try:
                    temp_path.unlink()
                except OSError:
                    pass

    def _build_home(self):
        self._clear()
        shell = tk.Frame(self.root, bg=BG, padx=34, pady=26)
        shell.pack(fill="both", expand=True)

        tk.Label(shell, text="CHRONOCOOP", bg=BG, fg=TEXT,
                 font=("Segoe UI", 21, "bold")).pack(anchor="w")
        tk.Label(shell, text="ONLINE", bg=BG, fg=ACCENT,
                 font=("Segoe UI", 8, "bold")).pack(anchor="w", pady=(0, 27))

        self._button(shell, "Criar sala", self.create_room, primary=True).pack(fill="x", ipady=9, pady=(0, 10))
        self._button(shell, "Entrar com código", self.show_join).pack(fill="x", ipady=9)

        bottom = tk.Frame(shell, bg=BG)
        bottom.pack(side="bottom", fill="x", pady=(22, 0))
        tk.Label(bottom, textvariable=self.status_var, bg=BG, fg=MUTED,
                 font=("Segoe UI", 9), wraplength=330, justify="left").pack(side="left", fill="x", expand=True)
        tk.Button(bottom, text="⚙", command=self.settings, bg=BG, fg=MUTED,
                  activebackground=BG, activeforeground=TEXT, bd=0, relief="flat",
                  font=("Segoe UI", 14), cursor="hand2").pack(side="right")

    def _button(self, parent, label, command, primary=False):
        bg = ACCENT if primary else PANEL
        fg = "#17191e" if primary else TEXT
        hover = "#e5b85f" if primary else PANEL_HOVER
        button = tk.Button(parent, text=label, command=command, bg=bg, fg=fg,
                           activebackground=hover, activeforeground=fg,
                           bd=0, relief="flat", cursor="hand2",
                           font=("Segoe UI", 11, "bold" if primary else "normal"),
                           padx=16, pady=10)
        button.bind("<Enter>", lambda _e: button.configure(bg=hover))
        button.bind("<Leave>", lambda _e: button.configure(bg=bg))
        return button

    def _clear(self):
        for child in self.root.winfo_children():
            child.destroy()

    def show_join(self):
        self._clear()
        shell = tk.Frame(self.root, bg=BG, padx=34, pady=26)
        shell.pack(fill="both", expand=True)
        tk.Label(shell, text="ENTRAR NA SALA", bg=BG, fg=TEXT,
                 font=("Segoe UI", 17, "bold")).pack(anchor="w", pady=(0, 24))
        tk.Label(shell, text="Código", bg=BG, fg=MUTED,
                 font=("Segoe UI", 9)).pack(anchor="w", pady=(0, 7))
        entry = ttk.Entry(shell, textvariable=self.code_var, font=("Consolas", 18), justify="center")
        entry.pack(fill="x", ipady=4)
        entry.focus_set()
        entry.bind("<Return>", lambda _e: self.join_room())
        buttons = tk.Frame(shell, bg=BG)
        buttons.pack(fill="x", side="bottom", pady=(25, 0))
        self._button(buttons, "Voltar", self._build_home).pack(side="left", fill="x", expand=True, padx=(0, 6), ipady=5)
        self._button(buttons, "Entrar", self.join_room, primary=True).pack(side="left", fill="x", expand=True, padx=(6, 0), ipady=5)
        self.status_var.set("")

    def settings(self):
        win = tk.Toplevel(self.root)
        win.title("Configurações")
        win.configure(bg=BG)
        win.resizable(False, False)
        win.transient(self.root)
        win.grab_set()
        win.geometry("520x390")
        frame = tk.Frame(win, bg=BG, padx=22, pady=18)
        frame.pack(fill="both", expand=True)
        tk.Label(frame, text="Configurações", bg=BG, fg=TEXT,
                 font=("Segoe UI", 15, "bold")).pack(anchor="w", pady=(0, 14))

        variables = {k: tk.StringVar(value=str(self.cfg.get(k, ""))) for k in ("mesen", "rom", "server_url")}
        fields = [("Mesen", "mesen", "exe"), ("ROM do Chrono Trigger", "rom", "rom"), ("Servidor (WSS)", "server_url", None)]
        for label, key, kind in fields:
            tk.Label(frame, text=label, bg=BG, fg=MUTED, font=("Segoe UI", 9)).pack(anchor="w", pady=(5, 3))
            row = tk.Frame(frame, bg=BG)
            row.pack(fill="x")
            ttk.Entry(row, textvariable=variables[key]).pack(side="left", fill="x", expand=True, ipady=3)
            if kind:
                tk.Button(row, text="…", width=3, command=lambda k=key, t=kind: self._browse(variables[k], t),
                          bg=PANEL, fg=TEXT, bd=0, relief="flat").pack(side="right", padx=(6, 0))

        tk.Label(frame, text="Use o endereço WSS do servidor online.", bg=BG, fg=MUTED,
                 font=("Segoe UI", 8)).pack(anchor="w", pady=(7, 0))

        def save():
            updated = {k: v.get().strip() for k, v in variables.items()}
            # O Render exibe HTTPS no painel, mas o cliente WebSocket precisa de WSS.
            server = updated["server_url"].strip().rstrip("/")
            if server.startswith("https://"):
                server = "wss://" + server[len("https://"):]
            elif server.startswith("http://"):
                server = "ws://" + server[len("http://"):]
            elif server and not server.startswith(("wss://", "ws://")):
                server = "wss://" + server
            updated["server_url"] = server
            self.cfg.update(updated)
            try:
                self._save_config()
            except OSError as exc:
                messagebox.showerror("ChronoCoop", f"Não foi possível salvar: {exc}", parent=win)
                return
            win.destroy()
            self.status_var.set("Configurações salvas.")

        self._button(frame, "Salvar", save, primary=True).pack(side="bottom", fill="x", pady=(17, 0), ipady=6)

    def _browse(self, variable: tk.StringVar, kind: str):
        if kind == "exe":
            path = filedialog.askopenfilename(title="Selecione o Mesen", filetypes=[("Executável", "*.exe"), ("Todos", "*.*")])
        else:
            path = filedialog.askopenfilename(title="Selecione a ROM", filetypes=[("ROM SNES", "*.sfc *.smc"), ("Todos", "*.*")])
        if path:
            variable.set(path)

    def _validate(self, role: str) -> bool:
        required = ["mesen", "rom"]
        missing = [key for key in required if not self.cfg.get(key) or not Path(self.cfg[key]).is_file()]
        if missing:
            messagebox.showinfo("Configurar jogo", "Selecione o Mesen e a ROM nas configurações.", parent=self.root)
            self.settings()
            return False
        if not self.cfg.get("server_url"):
            messagebox.showinfo("Servidor", "Configure o endereço do servidor nas configurações.", parent=self.root)
            self.settings()
            return False
        return True

    def create_room(self):
        if self.starting or self.active or not self._validate("p1"):
            return
        self._start_online("create")

    def join_room(self):
        code = "".join(ch for ch in self.code_var.get().upper().strip() if ch.isalnum())
        if len(code) != 6:
            messagebox.showinfo("Código", "Digite o código de 6 caracteres.", parent=self.root)
            return
        if self.starting or self.active or not self._validate("p2"):
            return
        self._start_online("join", code)

    def _clear_session_files(self):
        self.run_dir.mkdir(parents=True, exist_ok=True)
        for pattern in ("state_*.txt", "state_w_*.txt", "lock_*.txt", "gate_*.txt", "joint_*", "spec_*", "chat_*.txt", "chat_*.tmp", "*.incoming.tmp", "online_room_code.txt", "online_start.txt", "online_status.txt"):
            for old in self.run_dir.glob(pattern):
                try:
                    old.unlink()
                except OSError:
                    pass

    def _start_online(self, mode: str, code: str | None = None):
        if not BRIDGE.is_file():
            messagebox.showerror("ChronoCoop", "Arquivo de conexão não encontrado.", parent=self.root)
            return
        # Uma pasta por jogador: assim duas janelas do launcher no MESMO computador
        # nao disputam online_start.txt, online_status.txt, state_*.txt etc.
        self.run_dir = RUN_DIR / ("p1" if mode == "create" else "p2")
        self._clear_session_files()
        self.mode = mode
        self.starting = True
        self.code_shown = False
        self.code_marker = self.run_dir / "online_room_code.txt" if mode == "create" else None
        self.start_marker = self.run_dir / "online_start.txt"
        server = self.cfg["server_url"].strip()
        if mode == "create":
            self._show_room_starting()
        else:
            self._show_joining()
        cmd = [sys.executable, str(BRIDGE), "--server", server,
               "--mode", mode, "--directory", str(self.run_dir),
               "--start-file", str(self.start_marker)]
        if mode == "create":
            cmd += ["--code-file", str(self.code_marker)]
        else:
            cmd += ["--code", code or ""]
        log_path = self.run_dir / "online_bridge.log"
        try:
            self.bridge_log = open(log_path, "w", encoding="utf-8", errors="replace")
            self.bridge = subprocess.Popen(cmd, cwd=str(HERE), stdout=self.bridge_log,
                                           stderr=subprocess.STDOUT, **_hidden_console_kwargs())
        except (OSError, ValueError) as exc:
            self.starting = False
            if self.bridge_log:
                self.bridge_log.close()
                self.bridge_log = None
            messagebox.showerror("ChronoCoop", f"Não foi possível iniciar a conexão:\n{exc}", parent=self.root)
            self._build_home()
            return
        # o plano gratis do Render pode levar ~1 min para acordar
        self.deadline = time.monotonic() + 120
        self.root.after(150, self._poll_startup)

    def _show_room_starting(self):
        self._clear()
        frame = tk.Frame(self.root, bg=BG, padx=34, pady=28)
        frame.pack(fill="both", expand=True)
        tk.Label(frame, text="SUA SALA", bg=BG, fg=MUTED,
                 font=("Segoe UI", 9, "bold")).pack(anchor="w")
        self.room_code_label = tk.Label(frame, text="······", bg=BG, fg=ACCENT,
                                        font=("Consolas", 30, "bold"))
        self.room_code_label.pack(anchor="center", pady=(17, 8))
        self._button(frame, "Copiar código", self.copy_code).pack(fill="x", ipady=4)
        self.live_status = tk.Label(frame, text="Criando sala…", bg=BG, fg=MUTED,
                                    font=("Segoe UI", 9))
        self.live_status.pack(anchor="center", pady=(20, 0))
        self._button(frame, "Cancelar", self.cancel_session).pack(fill="x", side="bottom", ipady=3)

    def _show_joining(self):
        self._clear()
        frame = tk.Frame(self.root, bg=BG, padx=34, pady=28)
        frame.pack(fill="both", expand=True)
        tk.Label(frame, text="CONECTANDO", bg=BG, fg=TEXT,
                 font=("Segoe UI", 17, "bold")).pack(anchor="w", pady=(4, 18))
        self.live_status = tk.Label(frame, text="Entrando na sala…", bg=BG, fg=MUTED,
                                    font=("Segoe UI", 10))
        self.live_status.pack(anchor="w")
        self._button(frame, "Cancelar", self.cancel_session).pack(fill="x", side="bottom", ipady=4)

    def _poll_startup(self):
        if not self.starting or not self.bridge:
            return

        # P1 vê o código assim que a sala é criada, mas o jogo só abre quando
        # P1 e P2 confirmam presença e o servidor envia o sinal de início.
        if self.mode == "create" and not self.code_shown and self.code_marker and self.code_marker.is_file():
            try:
                self.room_code = self.code_marker.read_text(encoding="ascii").strip()
            except OSError:
                self.room_code = "------"
            if hasattr(self, "room_code_label"):
                self.room_code_label.configure(text=self.room_code)
            if hasattr(self, "live_status"):
                self.live_status.configure(text="Aguardando o outro jogador")
            self.code_shown = True
            self.deadline = 0  # a sala pode aguardar sem limite até o P2 entrar

        if self.start_marker and self.start_marker.is_file():
            self.starting = False
            try:
                self.start_marker.unlink(missing_ok=True)
            except OSError:
                pass
            if hasattr(self, "live_status"):
                self.live_status.configure(text="Conectado. Abrindo jogo…", fg=GREEN)
            try:
                role = "p1" if self.mode == "create" else "p2"
                game_script = self._write_script(role)
                mesen = Path(self.cfg["mesen"])
                rom = Path(self.cfg["rom"])
                if role == "p2":
                    rom = self._rom_for_p2(rom)
                self.game = subprocess.Popen([str(mesen), str(rom), str(game_script)],
                                             cwd=str(mesen.parent))
                self.active = True
                self.status_var.set("Partida em andamento.")
            except Exception as exc:
                self._stop_bridge()
                messagebox.showerror("ChronoCoop", f"Não foi possível abrir o jogo:\n{exc}", parent=self.root)
                self._build_home()
                return
            self.root.after(300, self._poll_network_status)
            self.root.after(800, self._check_processes)
            return

        if self.bridge.poll() is not None:
            self.starting = False
            error = self._read_error()
            self._stop_bridge()
            messagebox.showerror("Não foi possível conectar", error or "Verifique o código e tente novamente.", parent=self.root)
            self._build_home()
            return

        if self.deadline and time.monotonic() > self.deadline:
            self.starting = False
            self._stop_bridge()
            messagebox.showerror("Conexão", "A conexão demorou demais. Tente novamente.", parent=self.root)
            self._build_home()
            return
        self.root.after(150, self._poll_startup)

    def _rom_for_p2(self, rom: Path) -> Path:
        """No modo assistir o P2 recebe a memoria do P1 (inclusive o save). Para o Mesen
        nao sobrescrever o .srm de verdade do P2, ele joga com uma copia de outro nome."""
        copy = self.run_dir / ("ChronoCoop_P2" + rom.suffix.lower())
        try:
            if (not copy.is_file()) or copy.stat().st_size != rom.stat().st_size:
                shutil.copy2(rom, copy)
            return copy
        except OSError:
            return rom

    def _write_script(self, role: str) -> Path:
        from launcher_core import write_script
        return write_script(role, self.cfg, self.run_dir)

    def _poll_network_status(self):
        if not self.active:
            return
        status_path = self.run_dir / "online_status.txt"
        try:
            status = status_path.read_text(encoding="ascii").strip()
        except OSError:
            status = ""
        if hasattr(self, "live_status"):
            if status == "connected":
                self.live_status.configure(text="Jogador conectado" if self.mode == "create" else "Conectado")
                self.live_status.configure(fg=GREEN)
            elif status == "disconnected":
                self.live_status.configure(text="Jogador desconectado", fg=MUTED)
        self.root.after(700, self._poll_network_status)

    def _check_processes(self):
        if self.active and self.game and self.game.poll() is not None:
            self.active = False
            self._stop_bridge()
            self.status_var.set("Partida encerrada.")
            self._build_home()
        self.root.after(1000, self._check_processes)

    def copy_code(self):
        code = getattr(self, "room_code", "")
        if code:
            self.root.clipboard_clear()
            self.root.clipboard_append(code)
            self.live_status.configure(text="Código copiado", fg=GREEN)

    def cancel_session(self):
        self.starting = False
        self.active = False
        self._stop_bridge()
        if self.game and self.game.poll() is None:
            try:
                self.game.terminate()
            except OSError:
                pass
        self.game = None
        self.status_var.set("")
        self._build_home()

    def _stop_bridge(self):
        if self.bridge and self.bridge.poll() is None:
            try:
                self.bridge.terminate()
                self.bridge.wait(timeout=3)
            except (OSError, subprocess.TimeoutExpired):
                try:
                    self.bridge.kill()
                except OSError:
                    pass
        self.bridge = None
        if self.bridge_log:
            try:
                self.bridge_log.close()
            except OSError:
                pass
            self.bridge_log = None

    def _read_error(self) -> str:
        try:
            lines = (self.run_dir / "online_bridge.log").read_text(encoding="utf-8", errors="replace").splitlines()
            useful = [line for line in lines if line.strip()]
            return useful[-1] if useful else ""
        except OSError:
            return ""

    def on_close(self):
        if self.starting or self.active:
            if not messagebox.askyesno("Sair", "Encerrar a sala e o jogo?", parent=self.root):
                return
            self.cancel_session()
        self.root.destroy()


def launch_gui():
    try:
        root = tk.Tk()
    except tk.TclError as exc:
        print(f"Não foi possível abrir a interface: {exc}", file=sys.stderr)
        return 1
    ChronoCoopApp(root)
    root.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(launch_gui())
