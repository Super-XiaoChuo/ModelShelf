# Claude Code plugin for ModelShelf

Lets Claude Code know whether a model is on the Mac or on the NAS, and when a model the code needs is not on the Mac, has ModelShelf bring it back first. Needs ModelShelf.app installed and set up (0.9.0 or later; upgrade advice needs 0.10.0).

## Install

ModelShelf.app ships this plugin (same version as the app). In Claude Code, run:

```
/plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode
/plugin install modelshelf@modelshelf
```

In ModelShelf, **Settings → AI tools → Copy Install Commands** copies these two lines (when the app is not in /Applications, the path changes to match).

## What is inside

- `skills/modelshelf`: when and how to use it (before the code uses a model, run `ensure` first; check before downloading; when space runs short, ask the user before moving to the NAS; never move files itself; when the user asks about new versions, read the upgrade advice).
- `.mcp.json`: the MCP server `modelshelf`, with the tools `shelf_status`, `find_model`, `list_models`, `ensure_local`, `move_model`, `move_request_status`, `job_status`, `list_jobs`, `cancel_job`, `disk_space`, `model_advice`, `set_model_source`.
- `commands/upgrades.md`: `/modelshelf:upgrades`, asks ModelShelf which models have new versions and whether upgrading is worth it on this Mac. When the update check is off, it only reports what this Mac already knows and does not go online to look on the user's behalf.
- `hooks/hooks.json`: before Bash runs, if a model the command will read is on the NAS, it blocks once and gives the command to bring it back; before downloading a model ModelShelf already has, it asks the user to confirm; after the command runs, if a NAS model path shows up in the output, it reminds Claude.
- `bin/modelshelf`: finds the command line tool inside ModelShelf.app and hands over to it; while the plugin is enabled, it is on Claude's Bash PATH.

The hooks only read the `ai-index.json` that ModelShelf writes and do not connect to the app; if the app cannot be found or anything goes wrong, they let the command through.

For permissions, commands, exit codes and design details, see [docs/AI_INTEGRATION.md](../../docs/AI_INTEGRATION.md).
