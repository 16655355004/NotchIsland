#!/usr/bin/env python3
"""
NotchIsland read-only observer hook for ChatGPT Desktop (Codex app-server).

Contract compliance:
- 100% read-only: never modifies, blocks, or auto-approves any tool call or permission check.
- Emits empty stdout and exits 0 cleanly on every event.
- Atomically writes high-level session progress and alert events to:
  ~/Library/Application Support/NotchIsland/agy_status.json (with source="chatgpt")
"""

import fcntl
import json
import os
import re
import sys
import tempfile
import time
import uuid
from contextlib import contextmanager
from pathlib import Path

STATE_DIR = Path.home() / "Library" / "Application Support" / "NotchIsland"
STATE_FILE = STATE_DIR / "agy_status.json"
LOCK_FILE = STATE_DIR / "agy_status.lock"
CODEX_SESSION_INDEX = Path.home() / ".codex" / "session_index.jsonl"
MAX_SESSIONS = 8

APPROVAL_TOOLS = {
    "request_user_input",
    "ask_user",
    "ask_question",
    "ask_permission",
    "AskUserQuestion",
}

TOOL_LABELS = {
    "exec_command": "运行终端命令",
    "shell": "运行终端命令",
    "shell_command": "运行终端命令",
    "Bash": "运行终端命令",
    "write_stdin": "向终端输入",
    "apply_patch": "修改代码",
    "read_file": "读取文件",
    "Read": "读取文件",
    "view_file": "查看文件",
    "view_image": "查看图片",
    "write_file": "创建文件",
    "Write": "创建文件",
    "edit_file": "编辑代码",
    "Edit": "编辑代码",
    "MultiEdit": "批量改代码",
    "NotebookEdit": "编辑 Notebook",
    "grep_search": "搜索代码",
    "Grep": "搜索代码",
    "find_by_name": "查找文件",
    "Glob": "查找文件",
    "web_search": "网页搜索",
    "search_web": "网页搜索",
    "WebSearch": "网页搜索",
    "WebFetch": "读取网页",
    "tool_search": "检索工具",
    "update_plan": "更新任务计划",
    "TodoWrite": "更新步骤清单",
    "spawn_agent": "启动子任务",
    "Agent": "启动子任务",
    "Task": "启动子任务",
    "wait": "等待子任务",
    "request_user_input": "等待你的选择",
    "AskUserQuestion": "等待你的选择",
}


def truncate(text: str, limit: int = 96) -> str:
    cleaned = " ".join((text or "").split())
    if len(cleaned) <= limit:
        return cleaned
    return cleaned[: limit - 1] + "…"


@contextmanager
def state_file_lock():
    """Acquire an advisory exclusive lock shared with agy_status_hook.py."""
    lock_fd = None
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        lock_fd = os.open(str(LOCK_FILE), os.O_CREAT | os.O_RDWR, 0o600)
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
    except Exception:
        if lock_fd is not None:
            try:
                os.close(lock_fd)
            except OSError:
                pass
            lock_fd = None
    try:
        yield
    finally:
        if lock_fd is not None:
            try:
                fcntl.flock(lock_fd, fcntl.LOCK_UN)
            except OSError:
                pass
            try:
                os.close(lock_fd)
            except OSError:
                pass


def load_state() -> dict:
    try:
        if STATE_FILE.exists():
            data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
    except Exception:
        pass
    return {"sessions": {}, "latestAlert": None, "updatedAt": 0}


def save_state(data: dict) -> None:
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        fd, tmp_path = tempfile.mkstemp(prefix="chatgpt_status_", suffix=".tmp", dir=str(STATE_DIR))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            os.replace(tmp_path, STATE_FILE)
        except Exception:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
    except Exception:
        pass


def normalize_model(raw: str) -> str:
    val = (raw or "").strip()
    if not val:
        return ""
    if "/" in val:
        val = val.split("/")[-1]
    return val


def extract_workspace_name(cwd: str) -> str:
    cleaned = (cwd or "").strip().rstrip("/")
    if not cleaned or cleaned == "/":
        return "ChatGPT"
    home = str(Path.home()).rstrip("/")
    if cleaned == home:
        return "ChatGPT"
    base = os.path.basename(cleaned)
    return base or "ChatGPT"


def lookup_thread_title(session_id: str) -> str:
    if not session_id or not CODEX_SESSION_INDEX.is_file():
        return ""
    try:
        size = CODEX_SESSION_INDEX.stat().st_size
        read_len = min(size, 64 * 1024)
        with CODEX_SESSION_INDEX.open("rb") as f:
            if size > read_len:
                f.seek(size - read_len)
            chunk = f.read().decode("utf-8", errors="ignore")
        for line in reversed(chunk.splitlines()):
            line = line.strip()
            if not line or session_id not in line:
                continue
            obj = json.loads(line)
            if str(obj.get("id") or "") == session_id:
                name = str(obj.get("thread_name") or "").strip()
                if name:
                    return truncate(name, 64)
    except Exception:
        pass
    return ""


def peek_transcript_meta(transcript_path: str) -> tuple[str, str]:
    """Quickly read model & cwd from the head of a Codex rollout JSONL file."""
    if not transcript_path or not os.path.isfile(transcript_path):
        return ("", "")
    model = ""
    cwd = ""
    try:
        with open(transcript_path, "r", encoding="utf-8", errors="ignore") as f:
            for idx, line in enumerate(f):
                if idx >= 40:
                    break
                line = line.strip()
                if not line:
                    continue
                obj = json.loads(line)
                t = obj.get("type")
                pl = obj.get("payload")
                if not isinstance(pl, dict):
                    continue
                if t == "session_meta" and not cwd:
                    cwd = str(pl.get("cwd") or "")
                elif t == "turn_context" and not cwd:
                    cwd = str(pl.get("cwd") or "")
                elif t == "event_msg" and pl.get("type") == "thread_settings_applied":
                    settings = pl.get("thread_settings")
                    if isinstance(settings, dict) and settings.get("model"):
                        model = normalize_model(str(settings.get("model")))
                elif t == "token_usage_record" and pl.get("model"):
                    model = normalize_model(str(pl.get("model")))
                if model and cwd:
                    break
    except Exception:
        pass
    return (model, cwd)


def parse_tool_input(raw_input) -> dict:
    if isinstance(raw_input, dict):
        return raw_input
    if isinstance(raw_input, str) and raw_input.strip():
        try:
            parsed = json.loads(raw_input)
            if isinstance(parsed, dict):
                return parsed
        except Exception:
            pass
    return {}


def format_tool_label(tool_name: str) -> str:
    if not tool_name:
        return "执行操作"
    if tool_name in TOOL_LABELS:
        return TOOL_LABELS[tool_name]
    if tool_name.startswith("mcp__"):
        parts = [p for p in tool_name.split("__") if p]
        if len(parts) >= 2:
            return f"MCP: {truncate(parts[-1], 24)}"
    if tool_name.startswith("functions."):
        short = tool_name.split(".", 1)[1]
        return TOOL_LABELS.get(short, short)
    return truncate(tool_name, 28)


def extract_patch_filename(patch_text: str) -> str:
    if not patch_text:
        return ""
    m = re.search(r"^\*\*\* (?:Update|Add|Delete) File:\s*(.+)$", patch_text, flags=re.MULTILINE)
    if m:
        path = m.group(1).strip()
        return os.path.basename(path) or path
    return ""


def parse_codex_plan_steps(args: dict) -> list:
    raw_plan = args.get("plan")
    if not isinstance(raw_plan, list):
        return []
    steps = []
    for item in raw_plan[:12]:
        if not isinstance(item, dict):
            continue
        title = truncate(str(item.get("step") or item.get("title") or ""), 48)
        if not title:
            continue
        raw_status = str(item.get("status") or "pending").lower()
        if raw_status in ("completed", "done"):
            status = "done"
        elif raw_status in ("in_progress", "running"):
            status = "in_progress"
        elif raw_status in ("failed", "error"):
            status = "failed"
        else:
            status = "pending"
        steps.append({"title": title, "status": status})
    return steps


def summarize_permission_request(tool_name: str, args: dict, payload: dict) -> str:
    cmd = str(args.get("cmd") or args.get("command") or "").strip()
    if isinstance(args.get("command"), list):
        cmd = " ".join(str(x) for x in args["command"])
    reason = str(
        payload.get("message")
        or payload.get("reason")
        or args.get("justification")
        or args.get("reason")
        or ""
    ).strip()
    target_path = str(args.get("path") or args.get("file_path") or args.get("workdir") or "").strip()
    if cmd:
        return f"待执行命令：{truncate(cmd, 74)}"
    if reason:
        return truncate(reason, 84)
    if target_path:
        return f"待授权操作：{os.path.basename(target_path) or truncate(target_path, 68)}"
    if tool_name:
        return f"待授权工具：{format_tool_label(tool_name)}"
    return "请回到 ChatGPT 窗口确认是否继续执行"


def main() -> None:
    cli_event = sys.argv[1] if len(sys.argv) > 1 else ""

    raw = ""
    try:
        raw = sys.stdin.read()
    except Exception:
        raw = ""

    payload = {}
    if raw.strip():
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                payload = parsed
        except Exception:
            payload = {}

    event = str(
        payload.get("hook_event_name")
        or payload.get("hookEventName")
        or cli_event
        or ""
    ).strip()

    raw_session_id = str(
        payload.get("session_id")
        or payload.get("sessionId")
        or payload.get("thread_id")
        or payload.get("conversation_id")
        or "default"
    ).strip()

    # Prefix with chatgpt- so session IDs can never collide with Antigravity UUIDs
    session_key = f"chatgpt-{raw_session_id}"
    now = time.time()

    with state_file_lock():
        _update_state_locked(event, payload, raw_session_id, session_key, now)


def _update_state_locked(
    event: str,
    payload: dict,
    raw_session_id: str,
    session_key: str,
    now: float,
) -> None:
    state = load_state()
    sessions = state.get("sessions")
    if not isinstance(sessions, dict):
        sessions = {}

    transcript_path = str(payload.get("transcript_path") or payload.get("transcriptPath") or "").strip()
    cwd = str(payload.get("cwd") or "").strip()
    model = normalize_model(str(payload.get("model") or payload.get("modelName") or ""))

    if transcript_path and (not model or not cwd):
        peek_model, peek_cwd = peek_transcript_meta(transcript_path)
        if not model and peek_model:
            model = peek_model
        if not cwd and peek_cwd:
            cwd = peek_cwd

    session = sessions.get(session_key)
    if not isinstance(session, dict):
        session = {
            "id": session_key,
            "workspace": extract_workspace_name(cwd),
            "model": model or "GPT",
            "title": "",
            "status": "running",
            "focus": "",
            "lastTool": "",
            "lastError": "",
            "transcriptPath": transcript_path,
            "steps": [],
            "invocationCount": 0,
            "updatedAt": now,
            "startedAt": now,
            "waitingBackground": False,
            "source": "chatgpt",
            "cwd": cwd,
        }

    session["source"] = "chatgpt"
    if cwd:
        session["cwd"] = cwd
        session["workspace"] = extract_workspace_name(cwd)
    if model:
        session["model"] = model
    elif not session.get("model"):
        session["model"] = "GPT"
    if transcript_path:
        session["transcriptPath"] = transcript_path

    prev_status = session.get("status")
    prev_title = str(session.get("title") or "")
    prev_updated_at = float(session.get("updatedAt") or 0)

    prompt_text = str(payload.get("prompt") or payload.get("user_prompt") or "").strip()
    if prompt_text:
        session["title"] = truncate(prompt_text, 64)
    elif not prev_title:
        indexed_title = lookup_thread_title(raw_session_id)
        if indexed_title:
            session["title"] = indexed_title

    session["updatedAt"] = now
    alert = None

    if event == "SessionStart":
        session["status"] = "idle"
        session["focus"] = "ChatGPT 会话已就绪"
        session["lastError"] = ""
        session["startedAt"] = now
        session["waitingBackground"] = False

    elif event == "UserPromptSubmit":
        session["steps"] = []
        session["startedAt"] = now
        session["status"] = "running"
        session["waitingBackground"] = False
        session["lastError"] = ""
        session["focus"] = "正在思考与规划…"
        session["invocationCount"] = int(session.get("invocationCount") or 0) + 1

    elif event == "PermissionRequest":
        tool_name = str(payload.get("tool_name") or payload.get("toolName") or "")
        args = parse_tool_input(payload.get("tool_input") or payload.get("toolInput"))
        summary = summarize_permission_request(tool_name, args, payload)
        session["status"] = "needs_approval"
        session["waitingBackground"] = False
        session["lastTool"] = format_tool_label(tool_name)
        session["focus"] = summary
        alert = {
            "id": str(uuid.uuid4()),
            "conversationId": session_key,
            "kind": "approval",
            "title": "ChatGPT 等待你的授权",
            "subtitle": summary,
            "workspace": session.get("workspace", "ChatGPT"),
            "timestamp": now,
        }

    elif event == "PreToolUse":
        if prev_status in ("completed", "canceled", "error", "idle", "warning") or (
            prev_updated_at > 0 and (now - prev_updated_at) > 120
        ):
            session["startedAt"] = now
        session["waitingBackground"] = False
        tool_name = str(payload.get("tool_name") or payload.get("toolName") or "")
        args = parse_tool_input(payload.get("tool_input") or payload.get("toolInput"))
        label = format_tool_label(tool_name)
        session["lastTool"] = label

        if tool_name in APPROVAL_TOOLS:
            q_text = ""
            questions = args.get("questions")
            if isinstance(questions, list) and questions and isinstance(questions[0], dict):
                q_text = truncate(str(questions[0].get("question") or ""), 80)
            summary = q_text or truncate(str(args.get("question") or args.get("prompt") or "请回到 ChatGPT 窗口回答问题"), 84)
            session["status"] = "needs_approval"
            session["focus"] = summary
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": session_key,
                "kind": "approval",
                "title": "ChatGPT 需要你的选择",
                "subtitle": summary,
                "workspace": session.get("workspace", "ChatGPT"),
                "timestamp": now,
            }
        else:
            session["status"] = "running"
            if tool_name == "update_plan":
                parsed_steps = parse_codex_plan_steps(args)
                if parsed_steps:
                    session["steps"] = parsed_steps
                    active_step = next((s["title"] for s in parsed_steps if s["status"] == "in_progress"), "")
                    if active_step:
                        session["focus"] = active_step
            elif tool_name in ("exec_command", "shell", "shell_command", "Bash"):
                cmd = args.get("cmd") or args.get("command") or ""
                if isinstance(cmd, list):
                    cmd = " ".join(str(x) for x in cmd)
                cmd_str = str(cmd).strip()
                desc = str(args.get("description") or "").strip()
                summary = desc or cmd_str
                session["focus"] = f"运行命令：{truncate(summary, 52)}" if summary else "正在运行终端命令…"
                if summary:
                    session["lastTool"] = f"命令：{truncate(summary, 26)}"
            elif tool_name == "apply_patch":
                patch_text = str(args.get("input") or args.get("patch") or "")
                fname = extract_patch_filename(patch_text)
                if fname:
                    session["lastTool"] = f"修改：{truncate(fname, 26)}"
                    session["focus"] = f"正在修改 {fname}"
                else:
                    session["focus"] = "正在应用代码补丁…"
            else:
                file_path = str(args.get("path") or args.get("file_path") or "").strip()
                if file_path:
                    fname = os.path.basename(file_path)
                    session["lastTool"] = f"{label}：{truncate(fname, 24)}"
                    session["focus"] = f"正在{label} {fname}"
                elif not session.get("focus") or session.get("focus") == "正在思考与规划…":
                    session["focus"] = f"正在{label}…"

    elif event == "PostToolUse":
        tool_name = str(payload.get("tool_name") or payload.get("toolName") or "")
        args = parse_tool_input(payload.get("tool_input") or payload.get("toolInput"))
        err = str(payload.get("error") or "").strip()
        session["lastTool"] = format_tool_label(tool_name)
        if tool_name == "update_plan":
            parsed_steps = parse_codex_plan_steps(args)
            if parsed_steps:
                session["steps"] = parsed_steps
        if err:
            session["lastError"] = truncate(err, 90)
        session["status"] = "running"

    elif event == "SubagentStart":
        session["status"] = "running"
        agent_name = str(payload.get("agent_type") or payload.get("agent_name") or "").strip()
        session["focus"] = f"子任务运行中：{truncate(agent_name, 48)}" if agent_name else "子任务并行处理中…"

    elif event == "SubagentStop":
        if session.get("status") == "running":
            session["focus"] = "子任务已完成，正在汇总…"

    elif event == "Interrupt":
        session["status"] = "canceled"
        session["waitingBackground"] = False
        session["focus"] = "任务已手动中断"

    elif event == "SessionEnd":
        if session.get("status") in ("running", "needs_approval"):
            session["status"] = "idle"
            session["waitingBackground"] = False
            session["focus"] = "会话已结束"

    elif event == "Stop":
        err = str(payload.get("error") or "").strip()
        if err:
            session["status"] = "error"
            session["waitingBackground"] = False
            session["lastError"] = truncate(err, 90)
            session["focus"] = session["lastError"]
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": session_key,
                "kind": "error",
                "title": "ChatGPT 任务失败",
                "subtitle": session["lastError"],
                "workspace": session.get("workspace", "ChatGPT"),
                "timestamp": now,
            }
        else:
            session["status"] = "completed"
            session["waitingBackground"] = False
            session["lastError"] = ""
            for s in session.get("steps", []):
                if isinstance(s, dict) and s.get("status") == "in_progress":
                    s["status"] = "done"
            done_count = sum(1 for s in session.get("steps", []) if s.get("status") == "done")
            total_count = len(session.get("steps", []))
            progress_hint = f"已完成 {done_count}/{total_count} 步 · " if total_count > 0 else ""
            last_msg = truncate(str(payload.get("last_assistant_message") or ""), 72)
            base_sub = session.get("title") or last_msg or session.get("workspace") or "任务已完成"
            session["focus"] = "任务已完成"
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": session_key,
                "kind": "success",
                "title": "ChatGPT 任务完成",
                "subtitle": truncate(progress_hint + base_sub, 84),
                "workspace": session.get("workspace", "ChatGPT"),
                "timestamp": now,
            }

    sessions[session_key] = session

    sorted_items = sorted(
        sessions.items(),
        key=lambda kv: float(kv[1].get("updatedAt", 0)) if isinstance(kv[1], dict) else 0,
        reverse=True,
    )
    state["sessions"] = dict(sorted_items[:MAX_SESSIONS])
    state["updatedAt"] = now
    if alert is not None:
        state["latestAlert"] = alert

    save_state(state)


if __name__ == "__main__":
    main()
