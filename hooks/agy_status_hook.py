#!/usr/bin/env python3
"""
NotchIsland read-only observer hook for Antigravity.

Contract compliance:
- Never modifies, blocks, or auto-approves any Antigravity tool call or permission check.
- Outputs standard pass-through JSON (`{}` / `{"decision":""}` / empty on PreToolUse).
- Atomically writes high-level session progress and alert events to:
  ~/Library/Application Support/NotchIsland/agy_status.json
"""

from __future__ import annotations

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
BRAIN_DIR = Path.home() / ".gemini" / "antigravity" / "brain"
MAX_SESSIONS = 8
MAX_SUBAGENT_CACHE = 64
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
SENDER_UUID_RE = re.compile(r"sender=([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})")

SWARM_WAIT_TOOLS = {
    "swarm_wait",
}

SWARM_WORKER_ONLY_TOOLS = {
    "swarm_wait",
    "swarm_post",
    "swarm_read",
}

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
    "swarm": "调度 Swarm 协作",
    "swarm_wait": "等待 Swarm 协作",
    "swarm_post": "同步 Swarm 进度",
    "swarm_read": "读取 Swarm 看板",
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


def _shorten_subagent_role(raw_role: str) -> str:
    role = (raw_role or "").strip()
    if not role:
        return "子智能体"
    # "Swarm Worker (ui-designer)" -> "ui-designer"
    if "(" in role and role.endswith(")"):
        inner = role.split("(", 1)[1][:-1].strip()
        if inner:
            return truncate(inner, 24)
    return truncate(role, 24)


def _read_subagent_descriptor_from_parent(parent_id: str, child_id: str) -> dict | None:
    if not parent_id or parent_id == child_id:
        return None
    meta_path = BRAIN_DIR / parent_id / ".system_generated" / "subagents" / f"{child_id}.json"
    if not meta_path.is_file():
        return None
    try:
        data = json.loads(meta_path.read_text(encoding="utf-8"))
        desc = data.get("subagentDescriptor") if isinstance(data, dict) else None
        role = ""
        type_name = ""
        if isinstance(desc, dict):
            role = str(desc.get("role") or "").strip()
            type_name = str(desc.get("typeName") or "").strip()
        return {
            "parentId": parent_id,
            "role": _shorten_subagent_role(role or type_name),
            "isSwarm": "swarm" in role.lower() or type_name == "worker",
        }
    except Exception:
        return {"parentId": parent_id, "role": "子智能体", "isSwarm": False}


def _inspect_transcript_is_subagent(conv_id: str, payload: dict) -> dict | None:
    transcript_raw = str(payload.get("transcriptPath") or "").strip()
    candidates = []
    if transcript_raw:
        p = Path(transcript_raw)
        if p.name == "transcript_full.jsonl":
            compact = p.with_name("transcript.jsonl")
            if compact.is_file():
                candidates.append(compact)
        if p.is_file():
            candidates.append(p)
    if conv_id and conv_id != "default":
        default_compact = BRAIN_DIR / conv_id / ".system_generated" / "logs" / "transcript.jsonl"
        if default_compact.is_file() and default_compact not in candidates:
            candidates.append(default_compact)

    for path in candidates:
        try:
            with path.open("r", encoding="utf-8", errors="ignore") as f:
                first_lines = []
                for _ in range(3):
                    line = f.readline()
                    if not line:
                        break
                    first_lines.append(line.strip())
            if not first_lines:
                continue
            first_obj = json.loads(first_lines[0])
            if not isinstance(first_obj, dict):
                continue
            src = str(first_obj.get("source") or "")
            typ = str(first_obj.get("type") or "")
            if src == "USER_EXPLICIT" or typ == "USER_INPUT":
                return None
            if src == "SYSTEM" and typ == "SYSTEM_MESSAGE":
                combined = "\n".join(first_lines)
                is_swarm = "[swarm]" in combined.lower()
                parent_id = ""
                m = SENDER_UUID_RE.search(combined)
                if m and m.group(1) != conv_id:
                    parent_id = m.group(1)
                return {
                    "parentId": parent_id,
                    "role": "Swarm 协作" if is_swarm else "子智能体",
                    "isSwarm": is_swarm,
                }
        except Exception:
            continue
    return None


def detect_subagent_info(
    conv_id: str,
    payload: dict,
    sessions: dict,
    subagent_map: dict,
    last_user_input: str,
    now: float,
) -> dict | None:
    """Determines whether `conv_id` belongs to a Swarm worker or child subagent."""
    if not conv_id or conv_id == "default":
        return None

    # 1. Explicit payload hints (forward-compatible if Antigravity adds direct fields)
    explicit_parent = str(
        payload.get("parentConversationId") or payload.get("parent_conversation_id") or ""
    ).strip()
    if explicit_parent or payload.get("isSubagent") is True or payload.get("is_subagent") is True:
        role = _shorten_subagent_role(
            str(payload.get("subagentRole") or payload.get("agentRole") or payload.get("subagentType") or "")
        )
        info = {
            "parentId": explicit_parent,
            "role": role,
            "isSwarm": "swarm" in role.lower(),
            "updatedAt": now,
        }
        subagent_map[conv_id] = info
        return info

    # 2. Fast O(1) cache hit
    cached = subagent_map.get(conv_id)
    if isinstance(cached, dict):
        cached["updatedAt"] = now
        return cached

    # 3. Direct check against active/known parent sessions' `.system_generated/subagents/<conv_id>.json`
    for sid in sessions.keys():
        found = _read_subagent_descriptor_from_parent(sid, conv_id)
        if found is not None:
            found["updatedAt"] = now
            subagent_map[conv_id] = found
            return found

    # If the hook explicitly carried a real user prompt, it is a top-level user conversation
    if last_user_input:
        return None

    # 4. Check recent brain directories' `.system_generated/subagents/<conv_id>.json` (bounded scan)
    if UUID_RE.match(conv_id) and BRAIN_DIR.is_dir():
        try:
            recent_dirs = []
            with os.scandir(BRAIN_DIR) as it:
                for entry in it:
                    if entry.is_dir(follow_symlinks=False) and entry.name != conv_id and UUID_RE.match(entry.name):
                        try:
                            recent_dirs.append((entry.stat(follow_symlinks=False).st_mtime, entry.name))
                        except OSError:
                            continue
            recent_dirs.sort(reverse=True)
            for _, candidate_parent in recent_dirs[:24]:
                found = _read_subagent_descriptor_from_parent(candidate_parent, conv_id)
                if found is not None:
                    found["updatedAt"] = now
                    subagent_map[conv_id] = found
                    return found
        except OSError:
            pass

    # 5. Fallback: inspect first transcript lines (workers start with SYSTEM_MESSAGE, never USER_INPUT)
    transcript_hint = _inspect_transcript_is_subagent(conv_id, payload)
    if transcript_hint is not None:
        transcript_hint["updatedAt"] = now
        subagent_map[conv_id] = transcript_hint
        return transcript_hint

    return None


def _prune_subagent_map(subagent_map: dict) -> dict:
    if len(subagent_map) <= MAX_SUBAGENT_CACHE:
        return subagent_map
    sorted_items = sorted(
        subagent_map.items(),
        key=lambda kv: float(kv[1].get("updatedAt", 0)) if isinstance(kv[1], dict) else 0,
        reverse=True,
    )
    return dict(sorted_items[:MAX_SUBAGENT_CACHE])


def _handle_subagent_event(
    event: str,
    payload: dict,
    conv_id: str,
    subagent_info: dict,
    sessions: dict,
    now: float,
) -> dict | None:
    """
    Handles hook events fired by Swarm workers or child subagents:
    - Never creates a separate top-level session card (and removes stale ones).
    - Never emits `success` / `error` completion toasts on worker `Stop` (eliminates Swarm toast spam).
    - Rolls live worker activity into the parent/coordinator session so the notch stays alive.
    - Still forwards genuine user-approval requests (`ask_permission` / `ask_question`) to the user.
    """
    # Remove if previously tracked as a top-level session
    sessions.pop(conv_id, None)

    parent_id = str(subagent_info.get("parentId") or "")
    role_label = str(subagent_info.get("role") or "子智能体")
    is_swarm = bool(subagent_info.get("isSwarm"))
    parent = sessions.get(parent_id) if parent_id else None

    if event == "PreToolUse":
        tool_call = payload.get("toolCall") or {}
        tool_name = str(tool_call.get("name") or "")
        args = tool_call.get("args") if isinstance(tool_call.get("args"), dict) else {}

        needs_user_choice = False
        approval_title = "Antigravity 需要你的选择"
        prompt_summary = ""
        if tool_name in APPROVAL_TOOLS:
            needs_user_choice = True
            if tool_name == "ask_question":
                questions = args.get("questions")
                if isinstance(questions, list) and questions and isinstance(questions[0], dict):
                    q_text = truncate(str(questions[0].get("question") or ""), 72)
                    prompt_summary = q_text or "请回到窗口回答问题"
                else:
                    prompt_summary = truncate(str(args.get("question") or "请回到窗口选择方案"), 72)
            else:
                approval_title = "Antigravity 等待你的授权"
                cmd_text = str(args.get("command") or args.get("CommandLine") or args.get("commandLine") or "").strip()
                reason_text = str(args.get("reason") or args.get("description") or "").strip()
                if cmd_text:
                    prompt_summary = f"待执行命令：{truncate(cmd_text, 64)}"
                elif reason_text:
                    prompt_summary = truncate(reason_text, 72)
                else:
                    prompt_summary = "请回到窗口确认是否继续执行"
        else:
            artifact_meta = args.get("ArtifactMetadata")
            if isinstance(artifact_meta, dict) and artifact_meta.get("RequestFeedback") is True:
                needs_user_choice = True
                approval_title = "Antigravity 方案待确认"
                prompt_summary = truncate(str(artifact_meta.get("Summary") or "已生成方案，等待你确认继续"), 72)

        if needs_user_choice:
            target_workspace = (
                str(parent.get("workspace") or "") if isinstance(parent, dict) else ""
            ) or extract_workspace_name(payload)
            if isinstance(parent, dict):
                parent["updatedAt"] = now
                parent["status"] = "needs_approval"
                parent["focus"] = truncate(f"{role_label}：{prompt_summary}", 80)
            return {
                "id": str(uuid.uuid4()),
                "conversationId": parent_id or conv_id,
                "kind": "approval",
                "title": approval_title,
                "subtitle": truncate(f"[{role_label}] {prompt_summary}", 84),
                "workspace": target_workspace,
                "timestamp": now,
            }

        # Roll concise worker activity into the parent session while it waits on background/Swarm work
        if isinstance(parent, dict) and parent.get("status") == "running":
            parent["updatedAt"] = now
            if parent.get("waitingBackground"):
                prefix = f"Swarm · {role_label}" if is_swarm else role_label
                if tool_name == "update_focus" and args.get("focus"):
                    parent["focus"] = truncate(f"{prefix}：{args.get('focus')}", 80)
                elif tool_name == "run_command":
                    summary = str(args.get("toolSummary") or args.get("CommandLine") or "").strip()
                    detail = truncate(summary, 42) if summary else "运行命令"
                    parent["focus"] = truncate(f"{prefix}：{detail}", 80)
                elif tool_name not in SWARM_WAIT_TOOLS:
                    label = TOOL_LABELS.get(tool_name, tool_name or "执行中")
                    parent["focus"] = truncate(f"{prefix}：{label}", 80)

    elif event in ("PreInvocation", "PostToolUse", "PostInvocation"):
        if isinstance(parent, dict) and parent.get("status") == "running":
            parent["updatedAt"] = now

    elif event == "Stop":
        # Worker parked on swarm_wait or finished its subtask — NEVER emit a user-facing completion alert!
        if isinstance(parent, dict) and parent.get("status") == "running":
            parent["updatedAt"] = now

    return None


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
    subagent_map = state.get("subagentMap")
    if not isinstance(subagent_map, dict):
        subagent_map = {}

    last_user_input = str(payload.get("lastUserInput") or "").strip()

    # Detect Swarm workers and child subagents early so they never spam completion toasts
    # or crowd out top-level user conversations in NotchIsland.
    subagent_info = detect_subagent_info(
        conv_id=conv_id,
        payload=payload,
        sessions=sessions,
        subagent_map=subagent_map,
        last_user_input=last_user_input,
        now=now,
    )
    if subagent_info is not None:
        alert = _handle_subagent_event(event, payload, conv_id, subagent_info, sessions, now)
        state["sessions"] = sessions
        state["subagentMap"] = _prune_subagent_map(subagent_map)
        state["updatedAt"] = now
        if alert is not None:
            state["latestAlert"] = alert
        save_state(state)
        return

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
            "lastToolRaw": "",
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
        session["lastToolRaw"] = tool_name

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
        if tool_name:
            session["lastToolRaw"] = tool_name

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
        elif fully_idle is False or session.get("lastToolRaw") in SWARM_WAIT_TOOLS:
            # Antigravity paused its turn while background commands / subagents / Swarm workers are still executing.
            # Keep the session running so the top notch live activity stays visible until the whole task finishes!
            session["status"] = "running"
            session["waitingBackground"] = True
            session["lastError"] = ""
            existing_focus = str(session.get("focus") or "").strip()
            if session.get("lastToolRaw") in SWARM_WAIT_TOOLS:
                if not existing_focus or existing_focus in ("任务已完成", "正在思考与规划…", "后台任务运行中…"):
                    session["focus"] = "Swarm 子智能体协作中…"
            elif not existing_focus or existing_focus in ("任务已完成", "正在思考与规划…"):
                session["focus"] = "后台任务运行中…"
            elif not existing_focus.startswith("后台") and not existing_focus.startswith("Swarm"):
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

    # Also prune any stale cached subagent IDs from sessions
    for sub_id in list(subagent_map.keys()):
        if sub_id != conv_id:
            sessions.pop(sub_id, None)

    # Keep only the most recent MAX_SESSIONS entries
    sorted_items = sorted(
        sessions.items(),
        key=lambda kv: float(kv[1].get("updatedAt", 0)) if isinstance(kv[1], dict) else 0,
        reverse=True,
    )
    state["sessions"] = dict(sorted_items[:MAX_SESSIONS])
    state["subagentMap"] = _prune_subagent_map(subagent_map)
    state["updatedAt"] = now
    if alert is not None:
        state["latestAlert"] = alert

    save_state(state)


if __name__ == "__main__":
    main()
