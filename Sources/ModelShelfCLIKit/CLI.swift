import Darwin
import Foundation
import ModelShelfControl

public let cliVersion = "0.10.1"

struct UsageError: Error {
  var message: String
}

/// Options given on the command line or in the environment.
struct Options {
  var state = ProcessInfo.processInfo.environment["MODELSHELF_STATE"].flatMap { $0.isEmpty ? nil : $0 } ?? ControlPaths.defaultState
  var client = Options.defaultClient
  var json = false
  var launch = true
  var wait = false
  var timeout: Double = 100
  var to: String?
  var side: String?
  var all = false
  var refresh = false
  var words = [String]()

  static var defaultClient: String {
    let env = ProcessInfo.processInfo.environment
    if let name = env["MODELSHELF_CLIENT"], !name.isEmpty { return name }
    if env["CLAUDECODE"] == "1" { return "Claude Code" }
    return T("命令行", "Command line")
  }

  static func parse(_ args: [String]) throws -> Options {
    var o = Options()
    var i = 0
    func value(_ name: String) throws -> String {
      guard i + 1 < args.count else { throw UsageError(message: T("\(name) 需要一个值", "\(name) needs a value")) }
      i += 1
      return args[i]
    }
    while i < args.count {
      let arg = args[i]
      switch arg {
      case "--state": o.state = (try value(arg) as NSString).expandingTildeInPath
      case "--client": o.client = try value(arg)
      case "--json": o.json = true
      case "--no-launch": o.launch = false
      case "--wait": o.wait = true
      case "--no-wait": o.wait = false
      case "--all": o.all = true
      case "--refresh": o.refresh = true
      case "--timeout":
        guard let seconds = Double(try value(arg)), seconds >= 0 else { throw UsageError(message: T("--timeout 需要秒数", "--timeout needs seconds")) }
        o.timeout = seconds
      case "--to":
        let to = try value(arg).lowercased()
        guard to == "mac" || to == "nas" else { throw UsageError(message: T("--to 只能是 mac 或 nas", "--to is mac or nas")) }
        o.to = to
      case "--side":
        let side = try value(arg).lowercased()
        guard side == "mac" || side == "nas" else { throw UsageError(message: T("--side 只能是 mac 或 nas", "--side is mac or nas")) }
        o.side = side
      case "--help", "--version": o.words.append(arg)
      case "--": o.words += args[(i + 1)...]; i = args.count
      default:
        if arg.hasPrefix("--") && arg.count > 2 { throw UsageError(message: T("不认识的选项：\(arg)", "Unknown option: \(arg)")) }
        o.words.append(arg)
      }
      i += 1
    }
    return o
  }
}

public enum CLI {
  static var help: String {
    T("""
    modelshelf：让命令行和 AI 工具通过 ModelShelf 查找模型、按需在 Mac 和 NAS 之间搬运。
    所有搬运都由 ModelShelf 应用完成（逐文件 SHA-256 校验）；这个命令只发请求。

    用法：
      modelshelf status                    应用状态、两侧文件夹和空间
      modelshelf list [关键词] [--side mac|nas]
      modelshelf where <名字或路径>         模型在 Mac 还是 NAS
      modelshelf ensure <路径或名字>... [--wait] [--timeout 秒]
                                           确保模型在 Mac 上，不在就从 NAS 取回
      modelshelf move <名字或路径> --to mac|nas [--wait]
                                           搬到 NAS 每次都要用户在应用里确认
      modelshelf wait <任务号>... [--timeout 秒]
      modelshelf jobs [--all] | job <任务号> | cancel <任务号>
      modelshelf request <请求号> [--wait]  搬到 NAS 的确认结果
      modelshelf space                     两侧空间，和可以搬走的模型
      modelshelf advice [关键词] [--refresh] 这台 Mac 的硬件、各模型的使用情况和升级建议
                                           --refresh 先去 Hugging Face 检查一遍（需在设置里打开更新检查）
      modelshelf source <模型> <仓库>       记下模型来自哪个 Hugging Face 仓库（org/name 或链接）
      modelshelf mcp                       作为 MCP 服务器运行（stdio）

    选项：--json 输出 JSON；--no-launch 应用没在运行时不启动它；
          --state <目录> 或 MODELSHELF_STATE 指定配置目录；--client <名字> 显示在任务上。
    等待默认最多 100 秒（--timeout 0 不限）；没等完退出码 7，任务照常继续。
    退出码：0 成功；1 失败；3 连不上应用；4 没找到；5 需要用户处理；6 稍后再试；7 还在进行；64 用法错误。
    """, """
    modelshelf: find models and move them between the Mac and the NAS on demand, through ModelShelf.
    The ModelShelf app does every move (with SHA-256 checks of every file); this command only asks.

    Usage:
      modelshelf status                    the app, both folders and their space
      modelshelf list [word] [--side mac|nas]
      modelshelf where <name or path>      whether a model is on the Mac or the NAS
      modelshelf ensure <path or name>... [--wait] [--timeout s]
                                           make sure models are on the Mac, bringing them back if needed
      modelshelf move <name or path> --to mac|nas [--wait]
                                           every move to the NAS is confirmed by the user in the app
      modelshelf wait <task>... [--timeout s]
      modelshelf jobs [--all] | job <task> | cancel <task>
      modelshelf request <request> [--wait]  the answer to a move to the NAS
      modelshelf space                     space on both sides, and models that could go
      modelshelf advice [word] [--refresh] this Mac's hardware, how each model is used, and upgrade advice
                                           --refresh checks Hugging Face first (the update check must be on in Settings)
      modelshelf source <model> <repo>     remember which Hugging Face repository a model came from (org/name or a link)
      modelshelf mcp                       run as an MCP server (stdio)

    Options: --json prints JSON; --no-launch does not start the app when it is not running;
             --state <folder> or MODELSHELF_STATE picks the settings folder; --client <name> is shown on tasks.
    Waiting stops after 100 seconds by default (--timeout 0: no limit); then the exit code is 7 and the task goes on.
    Exit codes: 0 done; 1 failed; 3 app unreachable; 4 not found; 5 needs the user; 6 try again shortly; 7 still running; 64 usage.
    """)
  }

  public static func main(_ args: [String]) -> Int32 {
    ControlLanguage.loadFromApp()
    LineIO.ignoreBrokenPipes()
    // A Claude Code hook must never get in the way: handled before anything
    // else can fail, and always exits 0.
    if args.first == "hook" {
      Hook.run(Array(args.dropFirst()))
      return 0
    }
    let options: Options
    do { options = try Options.parse(args) } catch let error as UsageError {
      FileHandle.standardError.write(Data((error.message + "\n\n" + help + "\n").utf8))
      return Exit.usage
    } catch { return Exit.usage }
    var words = options.words
    guard !words.isEmpty else {
      print(help)
      return Exit.ok
    }
    let command = words.removeFirst()
    if ["help", "-h", "--help"].contains(command) {
      print(help)
      return Exit.ok
    }
    if ["version", "--version", "-v"].contains(command) {
      print("modelshelf \(cliVersion)")
      return Exit.ok
    }
    if command == "mcp" {
      MCPServer(state: options.state, launch: options.launch).run()
      return Exit.ok
    }
    let conn = Connection(state: options.state, client: options.client, cwd: FileManager.default.currentDirectoryPath, mayLaunch: options.launch)
    let commands = Commands(conn: conn, progress: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
    func need(_ count: Int, _ what: String) throws {
      guard words.count >= count else { throw UsageError(message: T("缺少\(what)", "Missing \(what)")) }
    }
    do {
      let outcome: Outcome
      switch command {
      case "status": outcome = try commands.status()
      case "list", "ls": outcome = try commands.list(filter: words.first, side: options.side)
      case "where", "find":
        try need(1, T("名字或路径", "a name or path"))
        outcome = try commands.locate(words.joined(separator: " "))
      case "ensure", "fetch":
        try need(1, T("路径或名字", "paths or names"))
        outcome = try commands.ensure(words, wait: options.wait, timeout: options.timeout)
      case "move":
        try need(1, T("名字或路径", "a name or path"))
        guard let to = options.to else { throw UsageError(message: T("move 需要 --to mac 或 --to nas", "move needs --to mac or --to nas")) }
        outcome = try commands.move(words.joined(separator: " "), to: to, wait: options.wait, timeout: options.timeout)
      case "wait":
        try need(1, T("任务号", "task ids"))
        outcome = try commands.waitJobs(words, timeout: options.timeout)
      case "jobs": outcome = try commands.jobs(all: options.all)
      case "job":
        try need(1, T("任务号", "a task id"))
        outcome = try commands.job(words[0])
      case "cancel":
        try need(1, T("任务号", "a task id"))
        outcome = try commands.cancel(words[0])
      case "request":
        try need(1, T("请求号", "a request id"))
        outcome = try commands.request(words[0], wait: options.wait, timeout: options.timeout)
      case "space": outcome = try commands.space()
      case "advice", "updates": outcome = try commands.advice(query: words.first, refresh: options.refresh, timeout: options.timeout)
      case "source":
        try need(2, T("模型和仓库", "a model and a repository"))
        outcome = try commands.setSource(words.dropLast().joined(separator: " "), repo: words.last!)
      default: throw UsageError(message: T("不认识的命令：\(command)", "Unknown command: \(command)"))
      }
      if options.json, let json = outcome.json {
        FileHandle.standardOutput.write(json + Data("\n".utf8))
      } else {
        // Results and "still running" go to stdout, failures to stderr.
        let text = outcome.text.joined(separator: "\n") + "\n"
        let normal = outcome.exit == Exit.ok || outcome.exit == Exit.stillRunning
        (normal ? FileHandle.standardOutput : FileHandle.standardError).write(Data(text.utf8))
      }
      return outcome.exit
    } catch let error as UsageError {
      FileHandle.standardError.write(Data((error.message + T("。运行 modelshelf help 查看用法。\n", ". Run modelshelf help for usage.\n")).utf8))
      return Exit.usage
    } catch {
      FileHandle.standardError.write(Data(("✗ " + error.localizedDescription + "\n").utf8))
      return Exit.unreachable
    }
  }
}
