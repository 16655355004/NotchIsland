#!/usr/bin/env python3
"""
NotchIsland read-only observer hook for Antigravity.

Contract compliance:
- Never modifies, blocks, or auto-approves any Antigravity tool call or permission check.
- Outputs standard pass-through JSON (`{}` / `{"decision":""}` / empty on PreToolUse).
- Atomically writes high-level session progress and alert events to:
  ~/Library/Application Support/NotchIsland/agy_status.json
"""

import fcntl
import json
import os
import sys
import tempfile
import time
import uuid
from contextlib import contextmanager
from pathlib import Path

STATE_DIR = Path.home() / "Library" / "Application Support" / "NotchIsland"
STATE_FILE = STATE_DIR / "agy_status.json"
LOCK_FILE = STATE_DIR / "agy_status.lock"
MAX_SESSIONS = 6

APPROVAL_TOOLS = {
    "ask_question",
    "ask_permission",
    "ask_custom_permission",
}

TOOL_LABELS = {
    "run_command": "运行终端命令",
    "read_file": "读取文件",
    "view_file": "查看文件",
    "write_file": "创建文件",
    "write_to_file": "写入文件",
    "edit_file": "编辑代码",
    "replace_file_content": "修改代码",
    "multi_replace_file_content": "批量修改代码",
    "grep_search": "搜索代码",
    "find_by_name": "查找文件",
    "search_web": "网页搜索",
    "invoke_subagent": "调用子任务",
    "update_steps": "更新步骤清单",
    "update_focus": "切换工作焦点",
    "ask_question": "等待你的选择",
    "ask_permission": "等待你的授权",
    "ask_custom_permission": "等待你的授权",
}


def emit_passthrough(event_name: str) -> None:
    if event_name == "Stop":
        sys.stdout.write('{"decision":""}\n')
    elif event_name == "PreToolUse":
        # Empty stdout leaves Antigravity's own permission decision completely untouched.
        pass
    else:
        sys.stdout.write("{}\n")
    sys.stdout.flush()


def truncate(text: str, limit: int = 96) -> str:
    cleaned = " ".join((text or "").split())
    if len(cleaned) <= limit:
        return cleaned
    return cleaned[: limit - 1] + "…"


@contextmanager
def state_file_lock():
    """Acquire an advisory exclusive lock so concurrent hook invocations never clobber updates."""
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
        fd, tmp_path = tempfile.mkstemp(prefix="agy_status_", suffix=".tmp", dir=str(STATE_DIR))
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


def extract_workspace_name(payload: dict) -> str:
    paths = payload.get("workspacePaths")
    if isinstance(paths, list) and paths:
        first = str(paths[0]).rstrip("/")
        if first:
            return os.path.basename(first) or first
    cwd = str(payload.get("cwd") or "").rstrip("/")
    if cwd and cwd != "/":
        return os.path.basename(cwd) or cwd
    return "Antigravity"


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

    event = str(payload.get("hookEventName") or cli_event or "")

    # Always emit pass-through response cleanly first so Antigravity is never blocked
    emit_passthrough(event)

    conv_id = str(payload.get("conversationId") or "default")
    now = time.time()

    with state_file_lock():
        _update_state_locked(event, payload, conv_id, now)


def _update_state_locked(event: str, payload: dict, conv_id: str, now: float) -> None:
    state = load_state()
    sessions = state.get("sessions")
    if not isinstance(sessions, dict):
        sessions = {}

    session = sessions.get(conv_id)
    if not isinstance(session, dict):
        session = {
            "id": conv_id,
            "workspace": extract_workspace_name(payload),
            "model": str(payload.get("modelName") or ""),
            "title": "",
            "status": "running",
            "focus": "",
            "lastTool": "",
            "lastError": "",
            "transcriptPath": "",
            "steps": [],
            "invocationCount": 0,
            "updatedAt": now,
            "startedAt": now,
            "waitingBackground": False,
        }

    workspace = extract_workspace_name(payload)
    if workspace:
        session["workspace"] = workspace
    if payload.get("modelName"):
        session["model"] = str(payload.get("modelName"))
    if payload.get("transcriptPath"):
        session["transcriptPath"] = str(payload.get("transcriptPath"))
    elif not session.get("transcriptPath") and conv_id and conv_id != "default":
        fallback_transcript = Path.home() / ".gemini" / "antigravity" / "brain" / conv_id / ".system_generated" / "logs" / "transcript.jsonl"
        if fallback_transcript.is_file():
            session["transcriptPath"] = str(fallback_transcript)

    prev_status = session.get("status")
    prev_title = str(session.get("title") or "")
    prev_updated_at = float(session.get("updatedAt") or 0)

    last_user_input = str(payload.get("lastUserInput") or "").strip()
    new_title = truncate(last_user_input, 64) if last_user_input else prev_title
    if last_user_input:
        session["title"] = new_title
    is_new_prompt = bool(last_user_input and prev_title and new_title != prev_title)

    session["updatedAt"] = now
    alert = None

    if event == "SessionStart":
        session["status"] = "idle"
        session["focus"] = "会话已启动"
        session["lastError"] = ""
        session["startedAt"] = now
        session["waitingBackground"] = False

    elif event == "PreInvocation":
        is_new_turn = (
            prev_status in ("completed", "canceled", "error", "idle", "warning")
            or is_new_prompt
            or (prev_updated_at > 0 and (now - prev_updated_at) > 120 and not session.get("waitingBackground"))
        )
        if is_new_turn:
            session["steps"] = []
            session["startedAt"] = now
        session["status"] = "running"
        session["waitingBackground"] = False
        session["lastError"] = ""
        inv = payload.get("invocationNum")
        if isinstance(inv, int):
            session["invocationCount"] = inv
        if not session.get("focus") or is_new_turn or prev_status != "running":
            session["focus"] = "正在思考与规划…"

    elif event == "PreToolUse":
        if prev_status in ("completed", "canceled", "error", "idle", "warning") or is_new_prompt:
            session["startedAt"] = now
            if is_new_prompt:
                session["steps"] = []
        session["waitingBackground"] = False
        tool_call = payload.get("toolCall") or {}
        tool_name = str(tool_call.get("name") or "")
        args = tool_call.get("args") if isinstance(tool_call.get("args"), dict) else {}

        label = TOOL_LABELS.get(tool_name, tool_name or "执行操作")
        session["lastTool"] = label

        # Detect explicit user approval / question / plan feedback requests (100% read-only; never blocks/modifies)
        needs_user_choice = False
        approval_title = "Antigravity 需要你的选择"
        prompt_summary = ""

        if tool_name in APPROVAL_TOOLS:
            needs_user_choice = True
            if tool_name == "ask_question":
                questions = args.get("questions")
                if isinstance(questions, list) and questions and isinstance(questions[0], dict):
                    q_text = truncate(str(questions[0].get("question") or ""), 78)
                    opts = questions[0].get("options")
                    opt_hint = f"（{len(opts)} 个选项）" if isinstance(opts, list) and opts else ""
                    prompt_summary = f"{q_text}{opt_hint}" if q_text else "请回到窗口回答问题"
                else:
                    prompt_summary = truncate(str(args.get("question") or args.get("reason") or "请回到窗口选择方案"), 84)
            else:
                approval_title = "Antigravity 等待你的授权"
                cmd_text = str(args.get("command") or args.get("CommandLine") or args.get("commandLine") or "").strip()
                target_path = str(args.get("path") or args.get("Path") or args.get("target") or "").strip()
                reason_text = str(args.get("reason") or args.get("description") or args.get("message") or "").strip()
                target_tool = str(args.get("toolName") or args.get("tool") or "").strip()

                if cmd_text:
                    prompt_summary = f"待执行命令：{truncate(cmd_text, 74)}"
                elif reason_text:
                    prompt_summary = truncate(reason_text, 84)
                elif target_path:
                    prompt_summary = f"待授权操作：{os.path.basename(target_path) or truncate(target_path, 68)}"
                elif target_tool:
                    prompt_summary = f"待授权工具：{truncate(target_tool, 68)}"
                else:
                    prompt_summary = "请回到窗口确认是否继续执行"
        else:
            artifact_meta = args.get("ArtifactMetadata")
            if isinstance(artifact_meta, dict) and artifact_meta.get("RequestFeedback") is True:
                needs_user_choice = True
                approval_title = "Antigravity 方案待确认"
                prompt_summary = truncate(str(artifact_meta.get("Summary") or "已生成方案，等待你确认继续"), 84)

        if needs_user_choice:
            session["status"] = "needs_approval"
            session["focus"] = prompt_summary or "等待你的确认或选择"
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": conv_id,
                "kind": "approval",
                "title": approval_title,
                "subtitle": prompt_summary or session.get("title") or session.get("workspace") or "请回到窗口确认",
                "workspace": session.get("workspace", ""),
                "timestamp": now,
            }
        else:
            session["status"] = "running"
            if tool_name == "update_focus" and args.get("focus"):
                session["focus"] = truncate(str(args.get("focus")), 80)
            elif tool_name == "update_steps" and isinstance(args.get("steps"), list):
                parsed_steps = []
                for s in args["steps"][:12]:
                    if isinstance(s, dict):
                        parsed_steps.append({
                            "title": truncate(str(s.get("title") or ""), 48),
                            "status": str(s.get("status") or "pending"),
                        })
                if parsed_steps:
                    session["steps"] = parsed_steps
                    active_step = next((s["title"] for s in parsed_steps if s["status"] == "in_progress"), "")
                    if active_step:
                        session["focus"] = active_step
            elif tool_name == "run_command":
                summary = str(args.get("toolSummary") or args.get("CommandLine") or "")
                session["focus"] = f"运行命令：{truncate(summary, 52)}" if summary else "正在运行终端命令…"
                if summary:
                    session["lastTool"] = f"命令：{truncate(summary, 28)}"
            elif tool_name in ("edit_file", "write_file", "write_to_file", "replace_file_content", "multi_replace_file_content"):
                file_path = str(args.get("Path") or args.get("TargetFile") or args.get("path") or "").strip()
                if file_path:
                    fname = os.path.basename(file_path)
                    session["lastTool"] = f"{label}：{truncate(fname, 26)}"
                    if not session.get("focus"):
                        session["focus"] = f"正在{label} {fname}"
            elif not session.get("focus"):
                session["focus"] = f"正在{label}…"

    elif event == "PostToolUse":
        tool_call = payload.get("toolCall") or {}
        tool_name = str(tool_call.get("name") or "")
        args = tool_call.get("args") if isinstance(tool_call.get("args"), dict) else {}
        err = str(payload.get("error") or "").strip()

        label = TOOL_LABELS.get(tool_name, tool_name or "工具执行")
        session["lastTool"] = label

        if tool_name == "update_focus" and args.get("focus"):
            session["focus"] = truncate(str(args.get("focus")), 80)
        elif tool_name == "update_steps" and isinstance(args.get("steps"), list):
            parsed_steps = []
            for s in args["steps"][:12]:
                if isinstance(s, dict):
                    parsed_steps.append({
                        "title": truncate(str(s.get("title") or ""), 48),
                        "status": str(s.get("status") or "pending"),
                    })
            if parsed_steps:
                session["steps"] = parsed_steps

        if err:
            session["lastError"] = truncate(err, 90)
            session["status"] = "running"
        else:
            session["status"] = "running"

    elif event == "PostInvocation":
        if session.get("status") == "needs_approval":
            session["status"] = "running"

    elif event == "Stop":
        reason = str(payload.get("terminationReason") or "")
        err = str(payload.get("error") or "").strip()
        fully_idle = payload.get("fullyIdle")

        if reason == "ERROR" or err:
            session["status"] = "error"
            session["waitingBackground"] = False
            session["lastError"] = truncate(err or "任务执行出错", 90)
            session["focus"] = session["lastError"]
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": conv_id,
                "kind": "error",
                "title": "Antigravity 任务失败",
                "subtitle": session["lastError"],
                "workspace": session.get("workspace", ""),
                "timestamp": now,
            }
        elif reason == "USER_CANCELED":
            session["status"] = "canceled"
            session["waitingBackground"] = False
            session["focus"] = "任务已手动取消"
        elif reason in ("MAX_INVOCATIONS", "MAX_FORCED_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED"):
            session["status"] = "warning"
            session["waitingBackground"] = False
            session["focus"] = "已达执行上限，等待你继续"
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": conv_id,
                "kind": "approval",
                "title": "Antigravity 已暂停",
                "subtitle": session.get("title") or "已达单轮上限，请查看是否继续",
                "workspace": session.get("workspace", ""),
                "timestamp": now,
            }
        elif fully_idle is False:
            # Antigravity paused its turn while background commands / subagents (`1 task running`) are still executing.
            # Keep the session running so the top notch live activity stays visible until the whole task finishes!
            session["status"] = "running"
            session["waitingBackground"] = True
            session["lastError"] = ""
            existing_focus = str(session.get("focus") or "").strip()
            if not existing_focus or existing_focus in ("任务已完成", "正在思考与规划…"):
                session["focus"] = "后台任务运行中…"
            elif not existing_focus.startswith("后台"):
                session["focus"] = truncate(f"后台运行 · {existing_focus}", 80)
        else:
            session["status"] = "completed"
            session["waitingBackground"] = False
            session["lastError"] = ""
            # Reconcile any step left in `in_progress` when the turn finishes normally
            for s in session.get("steps", []):
                if isinstance(s, dict) and s.get("status") == "in_progress":
                    s["status"] = "done"
            done_count = sum(1 for s in session.get("steps", []) if s.get("status") == "done")
            total_count = len(session.get("steps", []))
            progress_hint = f"已完成 {done_count}/{total_count} 步 · " if total_count > 0 else ""
            subtitle = progress_hint + (session.get("title") or session.get("workspace") or "任务已完成")
            session["focus"] = "任务已完成"
            alert = {
                "id": str(uuid.uuid4()),
                "conversationId": conv_id,
                "kind": "success",
                "title": "Antigravity 任务完成",
                "subtitle": truncate(subtitle, 84),
                "workspace": session.get("workspace", ""),
                "timestamp": now,
            }

    sessions[conv_id] = session

    # Keep only the most recent MAX_SESSIONS entries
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
