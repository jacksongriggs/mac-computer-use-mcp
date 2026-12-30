# Changelog

## Unreleased (jhg fork)

- Fixed blank captures of floating MainStage editors and missed pointer events inside hosted Audio Units.
- Menu bar: `list_menu` reads an app's menus (shortcuts, marks, disabled, submenus) and `click_menu_item` chooses an item by path with an accessibility press, in the background. Titles match exactly, then ignoring case and ellipsis; misses name the closest titles.
- `get_app_state` lists an app's other windows, reads an open modal dialog or sheet before the window behind it (which it marks as blocked), and takes `window` to read another one.
- Key scripts: `press_key` takes `steps` (`keydown shift`, `key a`, `sleep 0.3`, `keyup shift`) for held keys and chords in one call. Keys still down at the end, or when a step fails, are released. Up to 100 steps and 10 s.
- `foreground` brings the app forward for a key script; `auto_repeat` also sends key repeats, posted as hardware events with the app in front (no ⌘ or Ctrl; keys released if the server is stopped by a signal).
- Fix: an action that brings the app forward now brings your app back even when it fails.

## 0.1.2 (2026-10-15)

- Redesigned agent cursor, closer to Codex's: a rounded arrowhead without a tail (light grey, white edge) on a soft dark halo, readable on any background.
- The server becomes its own responsible process only when it runs from its app bundle. Run from a source folder in Documents, it used to wait for a folder-access prompt before it could even start.
- The agent cursor glides over 0.6 s with a gentle start and landing, so the motion stays visible and the click lands as it arrives (it used to cover 80% of the way in 0.1 s, then creep).

## 0.1.1 (2026-10-15)

- Fix: the agent cursor now glides to each target before acting. It used to appear and sway without moving, because macOS silently ignores animated `setFrameOrigin` on a window.

## 0.1.0 (2026-10-15)

First public release.

- MCP server over stdio with 11 tools: `list_apps`, `get_app_state`, `click`, `perform_secondary_action`, `set_value`, `select_text`, `scroll`, `drag`, `press_key`, `type_text`, `paste`.
- Background operation: accessibility actions first, other events posted to the target process only.
- Accessibility tree with stable element indices and diffs; window-only screenshots kept in memory.
- Per-app approval dialog (session / always / refuse), `apps` command, `--allow` and `--allow-all`.
- Password managers blocked, actions paused while the screen is locked, secure fields masked.
- Agent cursor and in-use badge, `--no-indicator` to turn them off.
- Permissions held by the app itself, not the launching terminal (`doctor` shows it).
- `jsonl` line protocol for apps that embed the engine.
