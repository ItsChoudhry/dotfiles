#!/usr/bin/env python3
"""Antigravity CLI (agy) lifecycle hook for tmux passthrough notifications.

Emits OSC 7501 (Program Status Protocol), OSC 9 (terminal notification), and
BEL to the active tmux pane TTY wrapped in tmux DCS passthrough so Termius on
iOS (and other OSC-capable outer terminals) receives live status updates and
alerts for done, failed, and waiting-for-input states—even from background
tmux windows.

Environment toggles:
  AGY_NOTIFY_DISABLED=1        Disable all hook output
  AGY_NOTIFY_OSC7501=1|0       Emit OSC 7501 status updates (default: 1)
  AGY_NOTIFY_OSC9=1|0          Emit OSC 9 notifications on alerts (default: 1)
  AGY_NOTIFY_OSC777=1|0        Emit OSC 777 notifications on alerts (default: 0)
  AGY_NOTIFY_BEL=1|0           Emit BEL on alerts (default: 1)
  AGY_NOTIFY_BYPASS_SANDBOX=1|0 Alert on BypassSandbox run_command (default: 1)
"""

from __future__ import annotations

import base64
import errno
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

# OSC 7501 spec byte limits (decoded UTF-8)
MAX_TITLE_BYTES = 192
MAX_MSG_BYTES = 2048
MAX_OSC9_CHARS = 200

FAILURE_REASONS = {
    "ERROR",
    "MAX_INVOCATIONS",
    "MAX_FORCED_INVOCATIONS",
    "MAX_TOKEN_BUDGET_EXCEEDED",
    "TERMINAL_CUSTOM_HOOK",
}

CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]+")
WHITESPACE_RE = re.compile(r"\s+")


def env_enabled(name: str, default: bool = True) -> bool:
    val = os.environ.get(name)
    if val is None or val == "":
        return default
    return val.strip().lower() not in {"0", "false", "off", "no"}


def clean_text(text: str, max_chars: int = 240) -> str:
    cleaned = CONTROL_RE.sub(" ", text or "")
    cleaned = WHITESPACE_RE.sub(" ", cleaned).strip()
    if len(cleaned) > max_chars:
        cleaned = cleaned[: max(1, max_chars - 1)].rstrip() + "…"
    return cleaned


def truncate_utf8(text: str, max_bytes: int) -> bytes:
    raw = text.encode("utf-8")
    if len(raw) <= max_bytes:
        return raw
    ellipsis = "…".encode("utf-8")
    budget = max(0, max_bytes - len(ellipsis))
    cut = raw[:budget]
    # Trim any incomplete UTF-8 continuation sequence at the end.
    while cut and (cut[-1] & 0xC0) == 0x80:
        cut = cut[:-1]
    if cut and (cut[-1] & 0x80) != 0:
        # Check if leading byte has enough bytes; decode safely.
        while cut:
            try:
                cut.decode("utf-8")
                break
            except UnicodeDecodeError:
                cut = cut[:-1]
    return cut + ellipsis


def b64_utf8(text: str, max_bytes: int) -> str:
    return base64.b64encode(truncate_utf8(text, max_bytes)).decode("ascii")


def in_tmux() -> bool:
    return bool(
        os.environ.get("TMUX")
        or os.environ.get("TMUX_PANE")
        or os.environ.get("TERM_PROGRAM") == "tmux"
    )


def wrap_tmux(seq: str) -> str:
    return "\x1bPtmux;" + seq.replace("\x1b", "\x1b\x1b") + "\x1b\\"


def build_osc7501(
    state: str,
    *,
    kind: str | None = None,
    title: str | None = None,
    msg: str | None = None,
    app: str = "agy",
) -> str:
    parts = [f"state={state}"]
    if state == "blocked" and kind:
        parts.append(f"kind={kind}")
    if app:
        parts.append(f"app={app}")
    if title:
        t = clean_text(title, max_chars=120)
        if t:
            parts.append(f"title={b64_utf8(t, MAX_TITLE_BYTES)}")
    if msg:
        m = clean_text(msg, max_chars=400)
        if m:
            parts.append(f"msg={b64_utf8(m, MAX_MSG_BYTES)}")
    return "\x1b]7501;" + ":".join(parts) + "\x1b\\"


def build_osc9(message: str) -> str:
    body = clean_text(message, max_chars=MAX_OSC9_CHARS)
    # Never allow body to start with "4;" (OSC 9;4 progress bar collision).
    if body.startswith("4;"):
        body = "agy: " + body
    return f"\x1b]9;{body}\x07"


def build_osc777(title: str, message: str) -> str:
    t = clean_text(title, max_chars=80).replace(";", ":")
    b = clean_text(message, max_chars=MAX_OSC9_CHARS).replace(";", ":")
    return f"\x1b]777;notify;{t};{b}\x07"


def _parent_pid(pid: int) -> int | None:
    try:
        stat = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8", errors="ignore")
        # Format: pid (comm) state ppid ... — find last ')' because comm may contain ')'
        rparen = stat.rfind(")")
        if rparen == -1:
            return None
        fields = stat[rparen + 2 :].split()
        if len(fields) < 2:
            return None
        ppid = int(fields[1])
        return ppid if ppid > 1 and ppid != pid else None
    except OSError:
        return None


def _find_ancestor_tty() -> str | None:
    pid: int | None = os.getpid()
    seen: set[int] = set()
    while pid and pid not in seen:
        seen.add(pid)
        for fd in (0, 1, 2):
            try:
                target = os.readlink(f"/proc/{pid}/fd/{fd}")
            except OSError:
                continue
            if target.startswith("/dev/pts/") or (
                target.startswith("/dev/tty") and target != "/dev/tty"
            ):
                if os.path.exists(target):
                    return target
        pid = _parent_pid(pid)
    return None


def resolve_tty(use_tmux: bool) -> str | None:
    override = os.environ.get("AGY_NOTIFY_TTY")
    if override:
        return override

    if use_tmux:
        pane = os.environ.get("TMUX_PANE", "").strip()
        cmd = ["tmux", "display-message", "-p"]
        if pane:
            cmd.extend(["-t", pane])
        cmd.append("#{pane_tty}")
        try:
            res = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            tty = res.stdout.strip()
            if res.returncode == 0 and tty and os.path.exists(tty):
                return tty
        except (OSError, subprocess.SubprocessError):
            pass

    ancestor_tty = _find_ancestor_tty()
    if ancestor_tty:
        return ancestor_tty

    if not use_tmux and os.path.exists("/dev/tty"):
        return "/dev/tty"

    return None


def write_tty(tty_path: str, payload: bytes) -> bool:
    if not payload:
        return True
    fd = -1
    try:
        fd = os.open(tty_path, os.O_WRONLY | os.O_NOCTTY | os.O_NONBLOCK)
        view = memoryview(payload)
        written = 0
        deadline = time.monotonic() + 0.25
        while written < len(view):
            try:
                n = os.write(fd, view[written:])
                if n <= 0:
                    break
                written += n
            except OSError as exc:
                if exc.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                    if time.monotonic() >= deadline:
                        break
                    time.sleep(0.01)
                    continue
                return False
        return written == len(view)
    except OSError:
        return False
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass


def emit(
    *,
    state: str,
    title: str,
    msg: str,
    kind: str | None = None,
    notify: bool = False,
) -> None:
    if env_enabled("AGY_NOTIFY_DISABLED", default=False):
        return

    use_tmux = in_tmux()
    tty_path = resolve_tty(use_tmux)
    if not tty_path:
        return

    chunks: list[str] = []

    if env_enabled("AGY_NOTIFY_OSC7501", default=True):
        osc7501 = build_osc7501(
            state,
            kind=kind,
            title=None if state == "clear" else title,
            msg=None if state == "clear" else msg,
        )
        chunks.append(wrap_tmux(osc7501) if use_tmux else osc7501)

    if notify:
        banner = f"{title}: {msg}" if msg else title
        if env_enabled("AGY_NOTIFY_OSC9", default=True):
            osc9 = build_osc9(banner)
            chunks.append(wrap_tmux(osc9) if use_tmux else osc9)
        if env_enabled("AGY_NOTIFY_OSC777", default=False):
            osc777 = build_osc777(title, msg or state)
            chunks.append(wrap_tmux(osc777) if use_tmux else osc777)
        if env_enabled("AGY_NOTIFY_BEL", default=True):
            # Raw BEL triggers tmux monitor-bell (!) and forwards to outer client
            # when bell-action=any and visual-bell=off.
            chunks.append("\x07")

    if chunks:
        write_tty(tty_path, "".join(chunks).encode("utf-8"))


def derive_title(payload: dict[str, Any]) -> str:
    cwd = payload.get("cwd")
    if not cwd:
        workspaces = payload.get("workspacePaths")
        if isinstance(workspaces, list) and workspaces:
            cwd = workspaces[0]
    project = Path(str(cwd)).name if cwd else ""
    project = clean_text(project, max_chars=48)
    if project and project not in {"/", "."}:
        return f"agy ({project})"
    return "agy"


def is_subagent(payload: dict[str, Any]) -> bool:
    conv_id = str(payload.get("conversationId") or "")
    root_id = str(payload.get("rootConversationId") or "")
    return bool(root_id and conv_id and root_id != conv_id)


def handle_stop(payload: dict[str, Any], title: str) -> dict[str, Any]:
    if is_subagent(payload):
        return {"decision": "allow"}

    reason = str(payload.get("terminationReason") or "").upper()
    error = clean_text(str(payload.get("error") or ""), max_chars=160)
    fully_idle = payload.get("fullyIdle", True)

    if reason == "USER_CANCELED":
        emit(state="clear", title=title, msg="", notify=False)
        return {"decision": "allow"}

    if reason in FAILURE_REASONS or error:
        if error:
            msg = f"Failed — {error}"
        else:
            label = reason.lower().replace("_", " ") if reason else "error"
            msg = f"Failed ({label})"
        emit(state="error", title=title, msg=msg, notify=True)
        return {"decision": "allow"}

    if fully_idle is False:
        emit(
            state="working",
            title=title,
            msg="Waiting on background tasks",
            notify=False,
        )
        return {"decision": "allow"}

    last_input = clean_text(str(payload.get("lastUserInput") or ""), max_chars=80)
    msg = f"Done — {last_input}" if last_input else "Done"
    emit(state="done", title=title, msg=msg, notify=True)
    return {"decision": "allow"}


def handle_pre_tool_use(payload: dict[str, Any], title: str) -> dict[str, Any]:
    tool_call = payload.get("toolCall") or {}
    if not isinstance(tool_call, dict):
        return {}

    name = str(tool_call.get("name") or "")
    args = tool_call.get("args") or {}
    if not isinstance(args, dict):
        args = {}

    if name == "ask_question":
        q_text = ""
        questions = args.get("questions")
        if isinstance(questions, list) and questions and isinstance(questions[0], dict):
            q_text = clean_text(str(questions[0].get("question") or ""), max_chars=140)
        msg = f"Waiting for input — {q_text}" if q_text else "Waiting for input"
        emit(state="blocked", kind="question", title=title, msg=msg, notify=True)
        return {}

    if name == "notify_user":
        if args.get("BlockedOnUser", True):
            summary = clean_text(str(args.get("Message") or ""), max_chars=140)
            msg = (
                f"Waiting for input — {summary}"
                if summary
                else "Waiting for input"
            )
            emit(state="blocked", kind="question", title=title, msg=msg, notify=True)
        return {}

    if (
        name == "run_command"
        and args.get("BypassSandbox") is True
        and env_enabled("AGY_NOTIFY_BYPASS_SANDBOX", default=True)
    ):
        summary = clean_text(
            str(args.get("toolSummary") or args.get("CommandLine") or ""),
            max_chars=120,
        )
        msg = (
            f"Waiting for permission — {summary}"
            if summary
            else "Waiting for permission"
        )
        emit(state="blocked", kind="permission", title=title, msg=msg, notify=True)
        return {}

    return {}


def handle_post_tool_use(payload: dict[str, Any], title: str) -> dict[str, Any]:
    tool_call = payload.get("toolCall") or {}
    if not isinstance(tool_call, dict):
        return {}

    name = str(tool_call.get("name") or "")
    args = tool_call.get("args") or {}
    if not isinstance(args, dict):
        args = {}

    if name in {"ask_question", "notify_user"} or (
        name == "run_command" and args.get("BypassSandbox") is True
    ):
        emit(state="working", title=title, msg="Working…", notify=False)
    return {}


def handle_pre_invocation(payload: dict[str, Any], title: str) -> dict[str, Any]:
    if is_subagent(payload):
        return {}
    if payload.get("invocationNum", 0) == 0:
        emit(state="working", title=title, msg="Working…", notify=False)
    return {}


def run_cli_test(mode: str) -> int:
    title = f"agy ({Path.cwd().name})"
    mode = mode.lower()
    if mode == "done":
        emit(state="done", title=title, msg="Test notification: Done", notify=True)
    elif mode in {"failed", "error"}:
        emit(state="error", title=title, msg="Test notification: Failed", notify=True)
    elif mode in {"waiting", "blocked", "input"}:
        emit(
            state="blocked",
            kind="question",
            title=title,
            msg="Test notification: Waiting for input",
            notify=True,
        )
    elif mode == "working":
        emit(state="working", title=title, msg="Test status: Working…", notify=False)
    elif mode == "clear":
        emit(state="clear", title=title, msg="", notify=False)
    else:
        print(
            "Usage: agy-tmux-notify.py --test <done|failed|waiting|working|clear>",
            file=sys.stderr,
        )
        return 2
    return 0


def main() -> int:
    if len(sys.argv) >= 2 and sys.argv[1] == "--test":
        mode = sys.argv[2] if len(sys.argv) >= 3 else "done"
        return run_cli_test(mode)

    try:
        raw = sys.stdin.read()
        payload = json.loads(raw) if raw.strip() else {}
        if not isinstance(payload, dict):
            payload = {}
    except Exception:
        payload = {}

    event = str(payload.get("hookEventName") or "")
    if not event and len(sys.argv) >= 2:
        event = sys.argv[1]

    title = derive_title(payload)

    try:
        if event == "Stop":
            result = handle_stop(payload, title)
        elif event == "PreToolUse":
            result = handle_pre_tool_use(payload, title)
        elif event == "PostToolUse":
            result = handle_post_tool_use(payload, title)
        elif event == "PreInvocation":
            result = handle_pre_invocation(payload, title)
        else:
            result = {}
    except Exception:
        result = {"decision": "allow"} if event == "Stop" else {}

    sys.stdout.write(json.dumps(result) + "\n")
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
