#!/usr/bin/env python3
"""Create a conservative Noctalia v5 native Luau plugin starter. Python 3.11+."""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

KINDS = (
    "starter", "widget", "panel", "service", "shortcut", "launcher_provider",
    "desktop_widget", "layer",
)
# Tags from the community catalog's allowed list, one set per scaffold kind.
KIND_TAGS = {
    "starter": ["bar", "panel", "service"], "widget": ["bar"], "panel": ["panel"],
    "service": ["service"], "shortcut": ["shortcut"], "launcher_provider": ["launcher"],
    "desktop_widget": ["desktop"], "layer": ["utility"],
}
PLUGIN_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$")


def lua_string(text: str) -> str:
    # JSON-escaped double-quoted strings are compatible with these ASCII source fields.
    import json
    return json.dumps(text, ensure_ascii=True)


def make_files(plugin_id: str, name: str, kind: str) -> dict[str, str]:
    import json
    owner, slug = plugin_id.split("/", 1)
    is_combo = kind == "starter"
    manifest = [
        f'id = "{plugin_id}"',
        f'name = {json.dumps(name, ensure_ascii=True)}',
        'version = "0.1.0"',
        f'plugin_api = {36 if kind == "layer" else 3}',
        f'author = "{owner}"',
        'license = "MIT"',
        f'description = {json.dumps(name + " native Luau plugin.", ensure_ascii=True)}',
        'icon = "puzzle"',
        f'tags = {json.dumps(KIND_TAGS[kind])}',
        'dependencies = []',
        '',
        '[[setting]]',
        'key = "label"',
        'type = "string"',
        'label_key = "settings.label.label"',
        f'default = {json.dumps(name, ensure_ascii=True)}',
    ]
    files: dict[str, str] = {}
    entries: list[tuple[str, str]] = []

    def entry(entry_type: str, entry_id: str, filename: str, props: list[str] | None = None) -> None:
        entries.append((entry_type, entry_id))
        manifest.extend(['', f'[[{entry_type}]]', f'id = "{entry_id}"', f'entry = "{filename}"'])
        manifest.extend(props or [])

    if kind in ("widget", "starter"):
        entry("widget", "status", "widget.luau")
        files["widget.luau"] = '''--!nonstrict
-- Each widget placement has its own VM.
local function render()
  local label = noctalia.getConfig("label") or "Status"
  local count = noctalia.state.get("count")
  barWidget.setGlyph("puzzle")
  barWidget.setText(count and (label .. ": " .. tostring(count)) or label)
  barWidget.setTooltip("Click to show details")
end

noctalia.state.watch("count", function(_) render() end)

function update()
  render()
end

function onClick()
''' + (f'  noctalia.togglePanel("{plugin_id}:panel")\n' if is_combo else '  noctalia.notify("Status", noctalia.getConfig("label") or "Hello")\n') + '''end

function onIpc(event, _payload)
  if event == "refresh" then render() end
end
'''
    if kind in ("panel", "starter"):
        entry("panel", "panel", "panel.luau", ["width = 380", "height = 230", 'placement = "floating"', 'position = "center"'])
        files["panel.luau"] = '''--!nonstrict
local count = noctalia.state.get("count") or 0

local function render()
  local label = noctalia.getConfig("label") or "Details"
  panel.render(ui.column({ padding = 16, gap = 14, fill = "surface" }, {
    ui.label({ text = label, fontSize = 20, fontWeight = "bold", color = "on_surface" }),
    ui.label({ text = "Count: " .. tostring(count), color = "on_surface_variant" }),
    ui.row({ gap = 8, align = "center" }, {
      ui.button({ text = "Refresh", variant = "primary", onClick = "refreshPanel" }),
      ui.button({ text = "Close", variant = "outline", onClick = "closePanel" }),
    }),
  }))
end

noctalia.state.watch("count", function(value)
  count = value or 0
  render()
end)

function onOpen(_context) render() end
function refreshPanel() count = noctalia.state.get("count") or 0; render() end
function closePanel() panel.close() end
function onIpc(event, _payload) if event == "refresh" then refreshPanel() end end
'''
    if kind in ("service", "starter"):
        entry("service", "service", "service.luau")
        files["service.luau"] = '''--!nonstrict
-- Starts on plugin load. No UI: share plain data with other entries.
local count = 0
noctalia.setUpdateInterval(1000)

function update()
  count = count + 1
  noctalia.state.set("count", count)
end

function onIpc(event, _payload)
  if event == "refresh" then update() end
end

function onExit(_signal)
  noctalia.log("Service stopped")
end
'''
    if kind == "shortcut":
        entry("shortcut", "toggle", "shortcut.luau")
        files["shortcut.luau"] = '''--!nonstrict
local enabled = noctalia.state.get("enabled") == true
local function render()
  shortcut.setLabel(noctalia.getConfig("label") or "Toggle")
  shortcut.setIcon(enabled and "check" or "x")
  shortcut.setActive(enabled)
  shortcut.setEnabled(true)
end
render()

function onClick()
  enabled = not enabled
  noctalia.state.set("enabled", enabled)
  render()
end
'''
    if kind == "launcher_provider":
        entry("launcher_provider", "search", "launcher.luau", ['prefix = "demo"', 'glyph = "search"', 'debounce_ms = 200'])
        files["launcher.luau"] = '''--!nonstrict
local choices = { "Apple", "Apricot", "Banana", "Blueberry", "Cherry" }

function onQuery(text)
  local results = {}
  local query = string.lower(text)
  for _, name in ipairs(choices) do
    if query == "" or string.find(string.lower(name), query, 1, true) then
      table.insert(results, { id = name, title = name, subtitle = noctalia.getConfig("label") or "Sample" })
    end
  end
  launcher.setResults(text, results) -- MUST echo onQuery's text.
end

function onActivate(id)
  noctalia.copyToClipboard(id, "text/plain")
end
'''
    if kind == "desktop_widget":
        entry("desktop_widget", "tile", "desktop.luau")
        files["desktop.luau"] = '''--!nonstrict
function update()
  desktopWidget.render(ui.column({ gap = 8, padding = 12, align = "center" }, {
    ui.glyph({ name = "puzzle", size = 28, color = "primary" }),
    ui.label({ text = noctalia.getConfig("label") or "Desktop tile", fontSize = 18 }),
    ui.label({ text = os.date("%H:%M"), color = "on_surface_variant" }),
  }))
end
'''
    if kind == "layer":
        # A lazy layer needs a live controller. Avoid an always-visible or keyboard-grabbing surface.
        entry("service", "controller", "controller.luau")
        entry("layer", "overlay", "layer.luau", [
            'layer = "top"', 'anchors = []', 'width = 340', 'height = 110',
            # Hidden until the controller calls noctalia.layer.show (visible defaults to false).
            'keyboard = "none"', 'click_through = true',
        ])
        files["controller.luau"] = '''--!nonstrict
-- Show and hide with: noctalia msg plugin AUTHOR/NAME:controller all show|hide
function onIpc(event, _payload)
  if event == "show" then
    noctalia.layer.show("overlay")
  elseif event == "hide" then
    noctalia.layer.hide("overlay")
  end
end
'''
        files["layer.luau"] = '''--!nonstrict
layer.render(ui.column({ padding = 16, gap = 8, fill = "surface", radius = 12 }, {
  ui.label({ text = noctalia.getConfig("label") or "Layer", fontSize = 20, color = "primary" }),
  ui.label({ text = "Plugin-owned Wayland layer", color = "on_surface" }),
}))
'''
    manifest.append('')
    files["plugin.toml"] = "\n".join(manifest)
    # Nested objects: the host flattens them to `settings.label.label`, and the
    # community catalog CI rejects dotted keys.
    files["translations/en.json"] = json.dumps({"settings": {"label": {"label": "Display label"}}}, indent=2) + "\n"

    entry_lines = "\n".join(f"| {kind_name.replace('_', ' ').capitalize()} | `{entry_id}` |" for kind_name, entry_id in entries)
    prefix_row = '| Launcher prefix | `/demo` |\n' if kind == "launcher_provider" else ''
    usage = (
        f'Place `{plugin_id}:status` on a bar and click it to open the panel, or run:\n\n'
        f'```sh\nnoctalia msg panel-toggle {plugin_id}:panel\n```\n' if is_combo else
        f'Place `{plugin_id}:status` on a bar.\n' if kind == "widget" else
        f'Open the panel with:\n\n```sh\nnoctalia msg panel-toggle {plugin_id}:panel\n```\n' if kind == "panel" else
        f'Show and hide the layer with `noctalia msg plugin {plugin_id}:controller all show` (or `hide`). '
        'Layer entries need plugin API 36 or newer (Noctalia v5.4.0+).\n' if kind == "layer" else
        f'Test IPC with `noctalia msg plugin {plugin_id}:service all refresh`.\n' if kind == "service" else
        'Type `/demo` in the launcher to see the sample results.\n' if kind == "launcher_provider" else
        'Enable the plugin and configure its entry through the Noctalia UI.\n'
    )
    files["README.md"] = f'''# {name}

{name} is a minimal Noctalia v5+ native Luau plugin generated from the `{kind}` starter.

## Plugin

| Field | Value |
| --- | --- |
| ID | `{plugin_id}` |
{entry_lines}
{prefix_row}
## Usage

Copy this directory to `$XDG_DATA_HOME/noctalia/plugins/{slug}/`, or add a `path` source pointing at the parent repository. Then enable it in **Settings → Plugins** or with:

```sh
noctalia msg plugins enable {plugin_id}
```

{usage}
## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `label` | `string` | `{name}` | Text the plugin shows. |

## Notes

- Set `plugin_api` to the *oldest required* feature level, not the latest advertised.
- Each entry runs in its own Luau VM; share values between entries with `noctalia.state`.
- Before publishing, add a `thumbnail.webp` and check this README against the catalog's rules.
- Static checks: `python3 /path/to/noctalia-plugin-development/scripts/validate_plugin.py .` and `noctalia plugins lint .`
- This plugin was scaffolded statically; verify it in a live Noctalia/Wayland session.
'''
    return files


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--id", required=True, help="Canonical ID, e.g. acme/clock")
    parser.add_argument("--name", help="Display name (default: title-cased plugin slug)")
    parser.add_argument("--kind", choices=KINDS, default="starter")
    parser.add_argument("--output", type=Path, required=True, help="New plugin directory (must not exist)")
    args = parser.parse_args()
    if not PLUGIN_ID.fullmatch(args.id):
        parser.error("--id must match author/plugin with letters, digits, underscore, hyphen or dot")
    if args.output.exists():
        parser.error(f"refusing to overwrite existing path: {args.output}")
    name = args.name or args.id.split("/", 1)[1].replace("-", " ").replace("_", " ").title()
    files = make_files(args.id, name, args.kind)
    for rel, content in files.items():
        path = args.output / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
    print(f"Created {args.kind} plugin {args.id} at {args.output}")
    print(f"Validate: python3 {Path(__file__).with_name('validate_plugin.py')} {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
