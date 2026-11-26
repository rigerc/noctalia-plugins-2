# Launcher Demo

Launcher Demo is a minimal Noctalia v5+ native Luau plugin generated from the `launcher_provider` starter.

## Plugin

| Field | Value |
| --- | --- |
| ID | `acme/launcher-demo` |
| Launcher provider | `search` |
| Launcher prefix | `/demo` |

## Usage

Copy this directory to `$XDG_DATA_HOME/noctalia/plugins/launcher-demo/`, or add a `path` source pointing at the parent repository. Then enable it in **Settings → Plugins** or with:

```sh
noctalia msg plugins enable acme/launcher-demo
```

Type `/demo` in the launcher to see the sample results.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `label` | `string` | `Launcher Demo` | Text the plugin shows. |

## Notes

- Set `plugin_api` to the *oldest required* feature level, not the latest advertised.
- Each entry runs in its own Luau VM; share values between entries with `noctalia.state`.
- Before publishing, add a `thumbnail.webp` and check this README against the catalog's rules.
- Static checks: `python3 /path/to/noctalia-plugin-development/scripts/validate_plugin.py .` and `noctalia plugins lint .`
- This plugin was scaffolded statically; verify it in a live Noctalia/Wayland session.
