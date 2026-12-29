"""Local ACP wire peer. Uses only stdio and a temporary request trace."""
import json
import os
import sys

scenario, trace_path = sys.argv[1:]
session = "work-session"
model, effort = "studio", "swift"
mode = "auto"
prompt_id = None
signed_out = scenario == "signed_out"


def send(**message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


def update(data, session_id=session):
    send(method="session/update", params={"sessionId": session_id, "update": data})


def config():
    if scenario == "default_model":
        return []
    levels = ["swift", "deliberate"] if model == "studio" else ["extensive"]
    controls = [
        {"id": "peer_models", "type": "select", "category": "model",
         "currentValue": model, "options": [
             {"group": "available", "name": "Available",
              "options": [{"value": "studio", "name": "Studio"},
                          {"value": "workbench", "name": "Workbench"}]},
         ]},
        {"id": "peer_effort", "type": "select", "category": "thought_level",
         "currentValue": effort,
         "options": [{"value": level, "name": level.title()} for level in levels]},
    ]
    if scenario in ("modern", "legacy", "mode_refused", "host"):
        controls.append({"id": "peer_mode", "type": "select", "category": "mode",
                         "currentValue": mode, "options": [
                             {"value": value, "name": value.title()}
                             for value in ("auto", "default", "read-only")
                         ]})
    return controls


with open(trace_path, "w", encoding="utf-8", buffering=1) as trace:
    trace.write(json.dumps({"receivedAppEnvironment": any(
        name in os.environ for name in ("MULTICA_TOKEN", "AIDEA_ACCESS_TOKEN")
    )}) + "\n")
    for line in sys.stdin:
        row = json.loads(line)
        trace.write(json.dumps(row) + "\n")
        method = row.get("method")
        params = row.get("params", {})
        request_id = row.get("id")
        if request_id == "permission":
            send(id=prompt_id, result={"stopReason": "end_turn"})
            continue
        if method == "initialize":
            send(id=request_id, result={
                "protocolVersion": 2 if scenario == "bad_version" else 1,
                "agentInfo": {"version": "test-peer"},
                "agentCapabilities": {
                    "loadSession": scenario != "no_load",
                    **({"_meta": {"authStatus": {}}} if scenario == "legacy" else {
                        "auth": {"status": {}, "logout": {}}, "sessionCapabilities": {"options": {}},
                    }),
                },
                "authMethods": [{"id": "native", "name": "Native login"}],
            })
        elif method == "authentication/status" and scenario == "legacy":
            send(id=request_id, result={"type": "chat-gpt", "email": "local@example.test"})
        elif method == "auth/status":
            account = {"label": "Local account", "active": True}
            if scenario in ("stable", "reopen", "missing_history", "no_load"):
                account["email"] = "stable@example.test"
            if scenario in ("identity_a", "identity_push"):
                account["label"] = "Account A"
            if scenario == "identity_b":
                account["label"] = "Account B"
            if scenario == "host":
                with open(os.path.join(os.environ["HOME"], "identity"), encoding="utf-8") as identity:
                    account["label"] = identity.read().strip()
                if account["label"] == "Stable":
                    account["email"] = "stable@example.test"
            if scenario == "late_account":
                account["label"] = "Account A"
                send(method="auth/status_update", params={"state": "authenticated",
                     "accounts": [{"label": "Account B", "active": True}]})
            send(id=request_id, result=(
                {"state": "unauthenticated"} if signed_out else
                {"state": "authenticated", "accounts": [account]}
            ))
        elif method == "session/options":
            send(id=request_id, result={"configOptions": config()})
        elif method == "session/new":
            send(id=request_id, result={"sessionId": session, "configOptions": config()})
        elif method == "session/load":
            if params["sessionId"] != session:
                send(id=request_id, error={"code": -32002, "message": "Gone"})
                continue
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Replayed"}})
            send(id=request_id, result={"configOptions": config()})
        elif method == "session/set_config_option":
            if params["configId"] == "peer_models":
                model = params["value"]
                effort = "extensive" if model == "workbench" else "swift"
            elif params["configId"] == "peer_effort":
                effort = params["value"]
            elif params["configId"] == "peer_mode":
                if scenario != "mode_refused":
                    mode = params["value"]
            else:
                raise AssertionError("Unknown control")
            send(id=request_id, result={"configOptions": config()})
        elif method == "session/prompt":
            if scenario == "exit":
                sys.exit(15)
            if scenario == "malformed":
                print("{", flush=True)
                continue
            if scenario == "no_cancel":
                continue
            if scenario in ("permission", "identity_push"):
                prompt_id = request_id
                send(id="permission", method="session/request_permission", params={
                    "sessionId": session, "toolCall": {"toolCallId": "tool", "title": "Edit file"},
                    "options": [{"kind": "allow_always", "optionId": "always"},
                                {"kind": "allow_once", "optionId": "once"},
                                {"kind": "reject_once", "optionId": "deny"}],
                })
                if scenario == "identity_push":
                    send(method="auth/status_update", params={"state": "authenticated",
                         "accounts": [{"label": "Account B", "active": True}]})
                    update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Late old reply"}})
                    send(id=request_id, result={"stopReason": "end_turn"})
                continue
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Wrong session"}}, "unrelated")
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Work response"}})
            if scenario == "sign_out":
                send(method="auth/status_update", params={"state": "unauthenticated"})
            send(id=request_id, result={"stopReason": "end_turn"})
        elif method == "session/cancel" and scenario != "no_cancel":
            send(id=prompt_id, result={"stopReason": "cancelled"})
        elif method == "authenticate":
            send(id=request_id, result={})
        elif method == "logout":
            signed_out = True
            send(id=request_id, result={})
        elif method != "session/cancel":
            raise AssertionError("Unexpected ACP method")
