# ModelShelf 的 Claude Code 插件

让 Claude Code 知道模型在 Mac 还是 NAS 上，代码要用的模型不在 Mac 上时先让 ModelShelf 取回。需要已安装并设置好的 ModelShelf.app（0.9.0 或更高；升级建议需要 0.10.0）。

## 安装

ModelShelf.app 里自带这个插件（和应用版本一致）。在 Claude Code 里运行：

```
/plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode
/plugin install modelshelf@modelshelf
```

ModelShelf 的 **设置 → AI 工具 → 复制安装命令** 会复制这两行（应用不在 /Applications 时路径会相应变化）。

## 里面有什么

- `skills/modelshelf`：什么时候用、怎么用（代码要用模型前先 `ensure`，下载前先查，空间不够时问用户再搬到 NAS，不自己搬文件；用户问到新版本时读升级建议）。
- `.mcp.json`：MCP 服务 `modelshelf`，工具有 `shelf_status`、`find_model`、`list_models`、`ensure_local`、`move_model`、`move_request_status`、`job_status`、`list_jobs`、`cancel_job`、`disk_space`、`model_advice`、`set_model_source`。
- `commands/upgrades.md`：`/modelshelf:upgrades`，问 ModelShelf 哪些模型有新版本、在这台 Mac 上值不值得升级。更新检查没打开时只说本机已知的，不替用户上网查。
- `hooks/hooks.json`：Bash 执行前，命令要读的模型在 NAS 上时拦一次并给出取回命令；下载 ModelShelf 已有的模型前请用户确认；执行后输出里出现 NAS 上的模型路径时提醒 Claude。
- `bin/modelshelf`：找到 ModelShelf.app 里的命令行再转交；插件启用期间它在 Claude 的 Bash PATH 上。

钩子只读 ModelShelf 写的 `ai-index.json`，不连应用；找不到应用或出任何错都直接放行。

权限、命令、退出码和设计细节见 [docs/AI_INTEGRATION.md](../../docs/AI_INTEGRATION.md)。
