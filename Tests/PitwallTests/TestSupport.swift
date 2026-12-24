import Testing
import Foundation
@testable import Pitwall

/// One JSONL record as a line.
func jsonl(_ o: [String: Any]) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self) + "\n"
}

func userRecord(_ text: String, cwd: String? = nil, entrypoint: String? = nil, branch: String? = nil) -> String {
    var o: [String: Any] = ["type": "user", "message": ["role": "user", "content": text], "timestamp": "2026-10-31T10:00:00.000Z"]
    if let cwd { o["cwd"] = cwd }
    if let entrypoint { o["entrypoint"] = entrypoint }
    if let branch { o["gitBranch"] = branch }
    return jsonl(o)
}

func assistantRecord(id: String, _ blocks: [[String: Any]]) -> String {
    jsonl(["type": "assistant", "message": ["id": id, "role": "assistant", "content": blocks]])
}

func toolResultRecord(id: String, _ content: String, isError: Bool = false) -> String {
    jsonl(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": content, "is_error": isError]]]])
}

/// A throwaway directory, deleted when the closure returns.
func withTempDir<T>(_ body: (URL) throws -> T) rethrows -> T {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    return try body(dir)
}

/// Stores are retained for the whole test run: `Conversation.store` is weak, as in the app (where `Store.shared` lives forever).
nonisolated(unsafe) private var retainedStores: [Store] = []

@MainActor func makeStore() -> Store {
    let s = Store(defaults: UserDefaults(suiteName: "pitwall-tests-\(UUID().uuidString)")!)
    retainedStores.append(s)
    return s
}

func sessionMeta(id: String = UUID().uuidString, cwd: String, title: String = "t", entrypoint: String? = "cli", path: String = "/dev/null") -> SessionMeta {
    SessionMeta(id: id, path: path, cwd: cwd, title: title, date: Date(), branch: nil, entrypoint: entrypoint, searchText: title.lowercased())
}

/// Polls until `cond` holds. It must *yield* (not block or spin the run loop): a test body already runs inside a
/// main-queue job, so the runner's main-queue callbacks are only delivered while the test is suspended.
@MainActor func waitUntil(_ timeout: Double = 10, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if cond() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return cond()
}

func withTempDirAsync<T>(_ body: (URL) async throws -> T) async rethrows -> T {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    return try await body(dir)
}

/// A stand-in for `claude -p --input-format stream-json …` that speaks the real wire protocol
/// (see docs/CLAUDE_CODE_PROTOCOL.md). Behaviour is chosen by the prompt text:
///   "approve" → asks for tool approval and reports the verdict · "hang" → waits for an interrupt · "/rename" → retitles the session, no turn · otherwise → replies.
/// Control requests it answers: initialize, interrupt, side_question, background_tasks, get_task_output, stop_task.
let fakeClaudeScript = #"""
#!/bin/bash
emit() { printf '%s\n' "$1"; }
sid="fake-session-1"
while IFS= read -r line; do
  rid=$(printf '%s' "$line" | sed -n 's/.*"request_id":"\([^"]*\)".*/\1/p')
  case "$line" in
    *'"subtype":"initialize"'*)
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{"commands":[{"name":"fake-cmd","description":"d"}],"models":[],"claude_code_version":"0.0.0-fake"}}}' ;;
    *'"subtype":"interrupt"'*)
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{}}}'
      emit '{"type":"result","subtype":"error_during_execution","is_error":true,"session_id":"'"$sid"'"}' ;;
    *'"subtype":"side_question"'*)
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{"response":"side answer","synthetic":false}}}' ;;
    *'"subtype":"background_tasks"'*)
      emit '{"type":"system","subtype":"task_updated","task_id":"t1","run_id":"r1","patch":{"is_backgrounded":true}}'
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{"backgrounded":true}}}' ;;
    *'"subtype":"get_task_output"'*)
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{"output":"tick 1\ntick 2\n","total_bytes":14,"truncated":false}}}' ;;
    *'"subtype":"stop_task"'*)
      emit '{"type":"system","subtype":"task_updated","task_id":"t1","run_id":"r1","patch":{"status":"killed","end_time":1793583301079}}'
      emit '{"type":"system","subtype":"task_notification","task_id":"t1","run_id":"r1","tool_use_id":"toolu_1","status":"stopped","output_file":"/tmp/t1.output","summary":"x"}'
      emit '{"type":"control_response","response":{"subtype":"success","request_id":"'"$rid"'","response":{}}}' ;;
    *'"type":"user"'*)
      emit '{"type":"system","subtype":"init","session_id":"'"$sid"'","model":"fake-model"}'
      case "$line" in
        *'rename"'*|*'/rename '*)   # a bare /rename: the CLI names the session itself and answers without a model turn
          emit '{"type":"system","subtype":"session_title_changed","title":"fake-generated-title","session_id":"'"$sid"'"}'
          emit '{"type":"result","subtype":"success","is_error":false,"num_turns":0,"result":"","session_id":"'"$sid"'","total_cost_usd":0.02}' ;;
        *approve*)
          emit '{"type":"stream_event","event":{"type":"message_start","message":{"id":"m1"}}}'
          emit '{"type":"control_request","request_id":"req1","request":{"subtype":"can_use_tool","tool_name":"Write","input":{"file_path":"/tmp/x","content":"hi"},"tool_use_id":"t1"}}'
          IFS= read -r reply
          case "$reply" in *'"behavior":"allow"'*) verdict="allowed" ;; *) verdict="denied" ;; esac
          emit '{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}'
          emit '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"'"$verdict"'"}}}'
          emit '{"type":"result","subtype":"success","is_error":false,"result":"'"$verdict"'","session_id":"'"$sid"'","total_cost_usd":0.01}' ;;
        *hang*) : ;;
        *)
          emit '{"type":"stream_event","event":{"type":"message_start","message":{"id":"m1"}}}'
          emit '{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}'
          emit '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"hello from fake"}}}'
          emit '{"type":"result","subtype":"success","is_error":false,"result":"hello from fake","session_id":"'"$sid"'","total_cost_usd":0.02}' ;;
      esac ;;
  esac
done
"""#

@MainActor private var fakeClaudeInUse = false

/// Points the app at the fake CLI for the duration of `body`. The path is process-wide and suites run side by side, so only
/// one test holds it at a time, and nothing may fall back to the real CLI meanwhile.
@MainActor func withFakeClaude<T>(_ body: () async throws -> T) async rethrows -> T {
    try await withTempDirAsync { dir in
        let path = dir.appendingPathComponent("claude")
        try? fakeClaudeScript.write(to: path, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        while fakeClaudeInUse { try? await Task.sleep(for: .milliseconds(10)) }
        fakeClaudeInUse = true
        let saved = (ClaudeRunner.pathOverride, ClaudeRunner.discoveryEnabled)
        (ClaudeRunner.pathOverride, ClaudeRunner.discoveryEnabled) = (path.path, false)
        defer { (ClaudeRunner.pathOverride, ClaudeRunner.discoveryEnabled) = saved; fakeClaudeInUse = false }
        return try await body()
    }
}

/// Parent of every suite that flips the global `AppSettings.shared.showAgents`. Turning it on or off posts a notification
/// that makes *every* store reset its agents, so two such suites running at once wipe each other's agents mid-test
/// (`.serialized` alone only orders tests within one suite). Nested suites run one after another.
@Suite(.serialized) enum AgentSettingGate {}
