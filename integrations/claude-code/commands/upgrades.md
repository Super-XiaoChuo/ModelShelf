---
description: Ask ModelShelf which models have newer versions and whether upgrading is worth it on this Mac
---

Use the ModelShelf skill's "Upgrade advice" section.

1. Run `modelshelf advice` (or the `model_advice` MCP tool). If the user asked for a fresh check ($ARGUMENTS contains "refresh" or "检查"), add `--refresh`.
2. If the reply is `updates_off`, tell the user the update check is off and how to turn it on, then summarise what ModelShelf already knows. Do not search the web.
3. Otherwise group the models by suggestion (upgrade, consider, skip) with the reasons ModelShelf gave, in the user's language. Name the guesses (`newer_repo`, `upstream_newer`) as guesses. List the models whose source is unknown and offer to help find it, searching only with public names.
4. For any download command, show it and ask before running it.
