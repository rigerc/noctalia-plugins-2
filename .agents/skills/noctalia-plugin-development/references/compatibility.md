# Plugin API compatibility — feature ledger

A plugin declares the **oldest** level it requires. This ledger is copied from upstream Noctalia `main` at commit `e0edd28` (2026-11-26) and covers levels 3–59. Keep the plugin level as low as practical.

**Release status at that commit:**

- Levels 3–43 are mapped to released versions by upstream (35–43 shipped in v5.4.0).
- Levels 44–53 shipped in **v5.5.0**: the v5.5.0 tag's `src/scripting/plugin_api.h` sets `kCurrentPluginApiVersion = 53`. Upstream's `docs/plugin-api.json` still lists them without a version (¹), so don't rely on that column for them.
- Levels 54–59 exist only on `main` and are **unreleased**. A plugin that needs them will not load on v5.5.0.

Always check the target host: `src/scripting/plugin_api.h` (`kCurrentPluginApiVersion`) in the matching source, or the installed build's behavior.

| API level | Noctalia release | Feature |
| ---: | --- | --- |
| 3 | v5.0.0-beta.3 | Mandatory `plugin_api` compatibility declaration, replacing `min_noctalia`. |
| 4 | v5.0.0-beta.4 | `noctalia.httpStream()` for streaming HTTP responses. |
| 5 | v5.0.0-beta.4 | `ui.dragSource()` and `ui.dropZone()` for declarative panel drag and drop. |
| 6 | v5.0.0-beta.4 | The `string_map` plugin setting type. |
| 7 | v5.0.0-beta.4 | The `allow_insecure_tls` HTTP request option. |
| 8 | v5.0.0-beta.4 | The `dismiss_on_outside_click` panel entry option. |
| 9 | v5.0.0-beta.5 | Luau closures directly in UI tree callback props. |
| 10 | v5.0.0-beta.5 | The `keyboard_focus` panel entry option. |
| 11 | v5.0.0-beta.5 | The `persistent` panel entry option. |
| 12 | v5.0.0-beta.5 | `noctalia.systemStats()`, `noctalia.cpuCores()`, and `noctalia.nowMs()`. |
| 13 | v5.0.0-beta.5 | The `capture_keys` panel entry option and the `onKey` callback. |
| 14 | v5.0.0-beta.5 | The `[widget.actions]` entry table, declaring bar gesture defaults. |
| 15 | v5.0.0-beta.6 | `noctalia.openSettings()`, opening the settings window at the plugin's own settings. |
| 16 | v5.0.0-beta.6 | Per-interface network rates, sample timestamps, and disk mount/stat APIs. |
| 17 | v5.0.0-beta.7 | Service entries start when the plugin is enabled instead of only at launch, and `onExit(signal, reason)` reports `reload`, `disable`, `uninstall`, or `shutdown`. |
| 18 | v5.0.0-beta.7 | `panel.setNeedsFrameTick(bool)`, delivering `onFrameTick(deltaMs)` to an open panel. |
| 19 | v5.0.0-beta.7 | Timezone support on `noctalia.formatTime`, `noctalia.isValidTimezone(name)`, and `noctalia.timeFormat()` / `noctalia.dateFormat()` mirroring `[shell].time_format` / `date_format`. |
| 20 | v5.0.0-beta.7 | `noctalia.sound.load()` and `noctalia.sound.play()` for plugin audio. |
| 21 | v5.0.0-beta.8 | The `ui.markdown` node, `submitOnEnter` on `ui.input`, and `stickToBottom` / `onScroll` / `scrollToBottomRev` on `ui.scroll`. |
| 22 | v5.0.0-beta.8 | `require("./path.luau")` loads relative `.luau` modules with entry-local caches and hot reload for loaded modules. |
| 23 | v5.0.0-beta.8 | `noctalia.readFileAsync(path, callback)` for bounded filesystem reads outside plugin VM workers. |
| 24 | v5.0.0-beta.9 | Argument-array form of `noctalia.runAsync()` for direct process execution without shell parsing. |
| 25 | v5.0.0-beta.9 | `noctalia.wallpaperPath(connector)` and `noctalia.setWallpaperMask(connector, mask)` for source-aligned desktop-widget occlusion masks. |
| 26 | v5.0.0-beta.9 | `noctalia.getSetting(path)` for reading any effective shell config value by TOML dotted path. |
| 27 | v5.0.0-beta.9 | `frameVisible` on `ui.input` for hiding the native input background and border. |
| 28 | v5.0.0-beta.9 | `panel.openContextMenu(request)` for native context menus in regular and persistent plugin panels. |
| 29 | v5.0.1 | `onPointerMove` and `onPointerLeave` callbacks on `ui.graph` nodes. |
| 30 | v5.0.1 | The `layer` panel entry option for choosing the layer-shell layer of a floating plugin panel. |
| 31 | v5.2.0 | `noctalia.getColor(role)` for reading colors from the active theme palette. |
| 32 | v5.2.0 | The `tooltip` prop on `ui.box`, `ui.row`, `ui.column`, and `ui.image`, shown on hover. |
| 33 | v5.3.0 | The `revealKey` prop on `ui.scroll` for scrolling a keyed child into view. |
| 34 | v5.3.0 | The `hover_highlight` widget entry option for opting out of the bar's whole-widget hover highlight. |
| 35 | v5.4.0 | `noctalia.idle.watch` and `noctalia.idle.unwatch` for compositor idle notifications, available to every entry kind. |
| 36 | v5.4.0 | `[[layer]]` entries for plugin-owned layer-shell surfaces, with `layer.*` and `noctalia.layer.show`, `hide`, and `configure`. |
| 37 | v5.4.0 | `noctalia.calendarEvents()` for reading the shell's synced calendar events. |
| 38 | v5.4.0 | `ui.dragSource()` and `ui.dropZone()` in bar widgets (`barWidget.render`), not only panels; `dragSource.grabCursor` and `dragSource.onClick` for a source that wraps a whole clickable item; `expandOnDrag` grows a zone along its thin axis. |
| 39 | v5.4.0 | `noctalia.osd.show(icon, value, opts)` for showing the shell OSD from plugins. |
| 40 | v5.4.0 | `ui.pixelStream` for showing frames from a companion process over a shared-memory socket protocol, with pointer, scroll, and keyboard callbacks. |
| 41 | v5.4.0 | `ui.colorPicker` for an inline color picker with optional alpha, hex-only or hidden inputs, swatches, and `onChange` / `onChangeEnd` callbacks. |
| 42 | v5.4.0 | `height = "content"` and `max_height` on `[[panel]]` entries: the panel follows the height of its rendered tree. |
| 43 | v5.4.0 | Container color roles (`primary_container`, `surface_container`, `surface_container_high`, `outline_variant`, `scrim`, ...). `surface_variant` and `outline` are retired as role names; use `surface_container` and `outline_variant`. |
| 44 | v5.5.0 ¹ | Palette JSON format 2: a top-level `"version": 2` and keys named after the color roles they set (`on_primary`, `surface_container`, terminal `selection_fg`). Plugins that write palette files in format 2 need this level; earlier shells only read format 1 (`mOnPrimary`, `mSurfaceVariant`, `selectionFg`). |
| 45 | v5.5.0 ¹ | `noctalia.umbriel.action` for sending typed actions straight to the Umbriel IPC socket, without spawning `umbriel msg`. |
| 46 | v5.5.0 ¹ | `noctalia.setGpuMonitoring(bool)` explicitly acquires or releases GPU sampling. `systemStats()` no longer enables GPU probes implicitly. |
| 47 | v5.5.0 ¹ | `secret = true` on a string, `string_list`, or `string_map` setting marks it as a credential that `noctalia config export --credentials omit\|blank` leaves out. |
| 48 | v5.5.0 ¹ | `onSuspend()` and `onResume()` on `[[service]]` entries, called when the system goes to sleep and wakes up. |
| 49 | v5.5.0 ¹ | `layer = "follow"` on a `[[panel]]` entry, which makes the floating panel use the shell's `shell.panel.floating_layer`. |
| 50 | v5.5.0 ¹ | The `fit` prop (`contain`/`cover`/`stretch`) on `ui.pixelStream`, with pointer positions mapped through the chosen fit. |
| 51 | v5.5.0 ¹ | `noctalia.mediaPlayer()` for reading the active MPRIS player, `ui.fillLabel` for progressive text fills, the `shadow` prop on `ui.label`, and `desktopWidget.setVisible`. |
| 52 | v5.5.0 ¹ | `translateX`, `translateY`, `scale`, `scaleX`, `scaleY`, and `rotation` props on every declarative `ui.*` node (paint-only transforms), plus `clip` on the Flex-backed containers (`ui.column`, `ui.row`, `ui.dragSource`, `ui.dropZone`) for clipped viewports and composited motion. |
| 53 | v5.5.0 ¹ | `noctalia.nightlight` for reading and changing the shell's night-light state, plus `noctalia.nightlight.watch` for state changes without polling. |
| 54 | **Unreleased** (main) | `noctalia.compositor.name`, `noctalia.compositor.subscribe`, and `noctalia.compositor.unsubscribe` for reading the session compositor's event stream (Umbriel, niri, Hyprland) over a connection the shell opens per subscription, without spawning a process. |
| 55 | **Unreleased** (main) | `ui.ring`, a natively drawn circular progress gauge with `progress`, `fill`, `track`, and `thickness` props. |
| 56 | **Unreleased** (main) | Action buttons on `noctalia.notify` and `noctalia.notifyError` through an options table (`actions`, `onAction`, `context`), plus `noctalia.openPath` and `noctalia.revealPath` for opening a file or showing it selected in the file manager. |
| 57 | **Unreleased** (main) | Held-key repeat notifications for captured panel keys through `onKey(chord, pressed, repeated)`, with a synthetic release when the panel closes or loses keyboard focus; earlier plugin API levels keep the filtered press/release pair. |
| 58 | **Unreleased** (main) | `noctalia.nightlight.setTemperature` for a runtime temperature override, plus the `temperatureOverride` field of the night-light snapshot. |
| 59 | **Unreleased** (main) | `pixelWidth`, `pixelHeight`, and `scaleFactor` fields on `noctalia.outputs()` tables: the output's displayed size in pixels and its effective, possibly fractional, scale. |

## Behavior that differs between v5.5.0 and main

- **Dropped style props.** On `main`, a retained `ui.box` resets `fill`, `radius`, `border` and `softness` to their defaults when a later render leaves them out, and the docs describe the same for other controls' style props. **In v5.5.0 a retained `ui.box` keeps the last `fill`, `radius`, `border` and `softness` it was given** (verified in the v5.5.0 `ui_tree_reconciler.cpp`). When a node can lose a border, fill or radius between renders, set the prop explicitly every render (for example `border = "#00000000", borderWidth = 0`) so it behaves the same on both.
- **Retired color roles.** API 43 retired `surface_variant` and `outline` as role names. Hosts still resolve them as aliases for `surface_container` and `outline_variant` and log a one-time deprecation warning. Use the new names when `plugin_api >= 43`.
- **Key repeats.** Panels whose plugin declares API ≥ 57 receive `onKey(chord, true, true)` repeats for held captured keys; lower levels keep the press/release pair. The level a plugin declares changes behavior here, not just availability.

## Recipe

1. Identify each capability from actual code and manifest, not from what Noctalia might support.
2. Set `plugin_api = max(required levels)` with minimum 3.
3. If the target Noctalia installation is older than that level, remove the feature or ship a separate compatible release; do not lower the number to silence a gate.
4. Call out any level above 53 as unreleased and test against the exact target build.

## Script validator limitations

`scripts/validate_plugin.py` reads its accepted range from `plugin-api.json`, scans common manifest keys and recognizable Lua calls/properties. It is not a full Luau parser and cannot infer all data-driven calls or custom module behavior. Treat its output as **preflight diagnostics**, not a guarantee of API compatibility.
