import Foundation
import ModelShelfControl

/// `modelshelf mcp`: a Model Context Protocol server on stdin/stdout (one
/// JSON-RPC message per line). The tools are the same requests as the
/// command line. The app is started only when a tool is called.
final class MCPServer {
  static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
  static let instructions = """
    ModelShelf moves AI model files between this Mac and a NAS, with SHA-256 checks, keeping each model's \
    path inside the library. Before running code that loads a model from the ModelShelf library folder, or \
    when a model path there is missing, call find_model or ensure_local: a missing model is often on the NAS \
    and comes back to the same path. Never move model files yourself (mv, cp, rsync) and never touch \
    .modelshelf-* folders. Moving a model to the NAS needs the user's confirmation in the app.
    """
  let state: String
  let launch: Bool
  private var client = "MCP"
  private let output = NSLock()
  private let calls = DispatchQueue(label: "modelshelf.mcp.calls", attributes: .concurrent)
  private let running = DispatchGroup()
  /// Where messages go: stdout, which carries nothing else in MCP mode.
  var sink: (Data) -> Void = { FileHandle.standardOutput.write($0) }

  init(state: String, launch: Bool) {
    self.state = state
    self.launch = launch
  }

  func run() {
    while let line = readLine(strippingNewline: true) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard !trimmed.isEmpty else { continue }
      guard let data = trimmed.data(using: .utf8), let message = try? JSONSerialization.jsonObject(with: data) else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        continue
      }
      if let batch = message as? [[String: Any]] {
        batch.forEach(handle)
      } else if let single = message as? [String: Any] {
        handle(single)
      }
    }
    running.wait()
  }
  /// Waits for tool calls still running (tests).
  func finish() { running.wait() }

  private func send(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    output.lock()
    sink(data)
    output.unlock()
  }
  private func reply(_ id: Any, result: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": result]) }
  private func reply(_ id: Any, error code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
  }

  func handle(_ message: [String: Any]) {
    guard let method = message["method"] as? String else { return }  // a response to us; none expected
    let params = message["params"] as? [String: Any] ?? [:]
    guard let id = message["id"], !(id is NSNull) else { return }  // a notification
    switch method {
    case "initialize":
      if let info = params["clientInfo"] as? [String: Any], let name = info["name"] as? String, !name.isEmpty {
        client = Self.clientName(name)
      }
      let asked = params["protocolVersion"] as? String ?? ""
      reply(id, result: [
        "protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
        "capabilities": ["tools": ["listChanged": false]],
        "serverInfo": ["name": "modelshelf", "title": "ModelShelf", "version": cliVersion],
        "instructions": Self.instructions,
      ])
    case "ping": reply(id, result: [:])
    case "tools/list": reply(id, result: ["tools": Self.tools])
    case "tools/call":
      let name = params["name"] as? String ?? ""
      let arguments = params["arguments"] as? [String: Any] ?? [:]
      running.enter()
      let client = self.client
      calls.async {
        defer { self.running.leave() }
        let (text, isError) = self.call(name, arguments, client: client)
        self.reply(id, result: ["content": [["type": "text", "text": text]], "isError": isError])
      }
    default: reply(id, error: -32601, "Method not found: \(method)")
    }
  }

  static func clientName(_ raw: String) -> String {
    let lower = raw.lowercased()
    if lower.contains("claude-code") || lower.contains("claude code") { return "Claude Code" }
    return String(raw.prefix(40))
  }

  /// Runs one tool; returns the text for the model and whether it failed.
  func call(_ name: String, _ arguments: [String: Any], client: String = "MCP") -> (String, Bool) {
    let cwd = FileManager.default.currentDirectoryPath
    let conn = Connection(state: state, client: client, cwd: cwd, mayLaunch: launch)
    let commands = Commands(conn: conn, progress: nil)
    func string(_ key: String) -> String? {
      (arguments[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }
    func seconds(_ key: String) -> Double {
      let raw = (arguments[key] as? NSNumber)?.doubleValue ?? 0
      return max(0, min(90, raw))
    }
    do {
      let outcome: Outcome
      switch name {
      case "shelf_status": outcome = try commands.status()
      case "list_models": outcome = try commands.list(filter: string("filter"), side: string("side"))
      case "find_model":
        guard let query = string("query") else { return ("Missing argument: query", true) }
        outcome = try commands.locate(query)
      case "ensure_local":
        var inputs = (arguments["paths"] as? [Any])?.compactMap { $0 as? String } ?? []
        if let single = string("path") { inputs.append(single) }
        guard !inputs.isEmpty else { return ("Missing argument: paths", true) }
        let wait = seconds("wait_seconds")
        outcome = try commands.ensure(inputs, wait: wait > 0, timeout: wait)
      case "move_model":
        guard let model = string("model"), let to = string("to")?.lowercased(), to == "mac" || to == "nas" else {
          return ("Needs model and to (mac or nas).", true)
        }
        let wait = seconds("wait_seconds")
        outcome = try commands.move(model, to: to, wait: wait > 0, timeout: wait)
      case "move_request_status":
        guard let id = string("id") else { return ("Missing argument: id", true) }
        let wait = seconds("wait_seconds")
        outcome = try commands.request(id, wait: wait > 0, timeout: wait)
      case "job_status":
        guard let id = string("id") else { return ("Missing argument: id", true) }
        let wait = seconds("wait_seconds")
        outcome = wait > 0 ? try commands.waitJobs([id], timeout: wait) : try commands.job(id)
      case "list_jobs": outcome = try commands.jobs(all: arguments["all"] as? Bool ?? false)
      case "cancel_job":
        guard let id = string("id") else { return ("Missing argument: id", true) }
        outcome = try commands.cancel(id)
      case "disk_space": outcome = try commands.space()
      case "model_advice":
        outcome = try commands.advice(query: string("filter"), refresh: arguments["refresh"] as? Bool ?? false, timeout: 90)
      case "set_model_source":
        guard let model = string("model"), let repo = string("repo") else { return ("Needs model and repo.", true) }
        outcome = try commands.setSource(model, repo: repo)
      default: return ("Unknown tool: \(name)", true)
      }
      var text = outcome.text.joined(separator: "\n")
      // The details for the model, except for long lists.
      if name != "list_models", let json = outcome.json, let body = String(data: json, encoding: .utf8), body.count < 20_000 {
        text += "\n\n" + body
      }
      let failed = outcome.exit != Exit.ok && outcome.exit != Exit.stillRunning
      return (text, failed)
    } catch {
      return ("✗ " + error.localizedDescription, true)
    }
  }

  static var tools: [[String: Any]] {
    func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
      var schema: [String: Any] = ["type": "object", "properties": properties]
      if !required.isEmpty { schema["required"] = required }
      return schema
    }
    let wait: [String: Any] = [
      "type": "number", "minimum": 0, "maximum": 90,
      "description": "Seconds to wait for the move to finish (0 = return at once, max 90). The move continues after the wait ends; call job_status again.",
    ]
    func readOnly(_ title: String) -> [String: Any] { ["title": title, "readOnlyHint": true, "openWorldHint": false] }
    return [
      ["name": "shelf_status", "description": "ModelShelf status: the Mac and NAS library folders, whether they are connected, free space, AI access level, tasks in progress.",
       "inputSchema": object([:]), "annotations": readOnly("ModelShelf status")],
      ["name": "find_model", "description": "Find where a model is (Mac, current NAS location, or another saved NAS location) by name or by path. A path missing on the Mac usually means the model is on the NAS at the same path inside the library.",
       "inputSchema": object(["query": ["type": "string", "description": "Model name, a path inside the library (absolute, ~/..., or relative to the library), or a file inside the model."]], required: ["query"]),
       "annotations": readOnly("Find a model")],
      ["name": "list_models", "description": "List the models on the Mac and on the current NAS location.",
       "inputSchema": object([
         "side": ["type": "string", "enum": ["mac", "nas"], "description": "Only this side."],
         "filter": ["type": "string", "description": "Only names or paths containing this text."],
       ]), "annotations": readOnly("List models")],
      ["name": "ensure_local", "description": "Make sure models are on this Mac before code uses them. Models already on the Mac are left alone; models on the current NAS location are brought back to the same path (verified copy). Returns task ids; use wait_seconds or job_status to wait.",
       "inputSchema": object([
         "paths": ["type": "array", "items": ["type": "string"], "description": "Paths the code will load (files or folders) or model names."],
         "wait_seconds": wait,
       ], required: ["paths"]),
       "annotations": ["title": "Bring models to the Mac", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false]],
      ["name": "move_model", "description": "Move one model to the Mac or to the NAS. Moving to the NAS frees space on the Mac but must be allowed by the user in the ModelShelf app: it returns a request id; check it with move_request_status. Only do this when the user asked for it or agreed.",
       "inputSchema": object([
         "model": ["type": "string", "description": "Model name or path."],
         "to": ["type": "string", "enum": ["mac", "nas"]],
         "wait_seconds": wait,
       ], required: ["model", "to"]),
       "annotations": ["title": "Move a model", "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false]],
      ["name": "move_request_status", "description": "The user's answer to a move to the NAS (pending, allowed with its task, denied, expired).",
       "inputSchema": object(["id": ["type": "string"], "wait_seconds": wait], required: ["id"]),
       "annotations": readOnly("Move request status")],
      ["name": "job_status", "description": "Progress of a move task; with wait_seconds, waits for it to finish. finished=true with needsUser=true means the user has to act in the app.",
       "inputSchema": object(["id": ["type": "string", "description": "Task id (the first 8 characters are enough)."], "wait_seconds": wait], required: ["id"]),
       "annotations": readOnly("Task status")],
      ["name": "list_jobs", "description": "Move tasks in progress and the latest finished ones.",
       "inputSchema": object(["all": ["type": "boolean", "description": "Include every finished task."]]),
       "annotations": readOnly("List tasks")],
      ["name": "cancel_job", "description": "Cancel a move task that an AI tool started and that has not placed the model yet. Tasks the user started cannot be cancelled here.",
       "inputSchema": object(["id": ["type": "string"]], required: ["id"]),
       "annotations": ["title": "Cancel a task", "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false]],
      ["name": "disk_space", "description": "Free space on the Mac and the NAS, and the largest Mac models not in use that could be moved to the NAS.",
       "inputSchema": object([:]), "annotations": readOnly("Disk space")],
      ["name": "model_advice", "description": "For upgrade advice: this Mac's hardware (chip, memory, GPU memory usable for weights), free space, how each model has been used (days used in the last 30/90 days, by which programs, fetches), where each model was downloaded from on Hugging Face, newer versions ModelShelf found, and its rule-based advice (upgrade / consider / skip) with reasons and a download command. Findings of kind new_generation name a newer generation of the model a local copy was made from (same author; renamed successors included), with its facts and copies in the local copy's format under generation.conversions and a separate generationAdvice; it is at most a 'consider', never a drop-in replacement. latest_generation means the upstream model is still the newest. Findings of kind newer_repo/upstream_newer are guesses from names; check them before recommending. Models without a source were not recognised: research them and record the source with set_model_source.",
       "inputSchema": object([
         "filter": ["type": "string", "description": "Only models whose name or path contains this text."],
         "refresh": ["type": "boolean", "description": "Check Hugging Face again first (takes up to a minute; only when the user turned on the update check)."],
       ]), "annotations": ["title": "Model upgrade advice", "readOnlyHint": true, "openWorldHint": true]],
      ["name": "set_model_source", "description": "Record which Hugging Face repository a model was downloaded from, so ModelShelf can check it for updates. ModelShelf verifies the repository (and, when the folder records a commit, that the commit is in it).",
       "inputSchema": object([
         "model": ["type": "string", "description": "Model name or path."],
         "repo": ["type": "string", "description": "org/name or a huggingface.co link."],
       ], required: ["model", "repo"]),
       "annotations": ["title": "Set a model's source", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": true]],
    ]
  }
}
