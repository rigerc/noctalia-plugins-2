# Layer Demo

Layer Demo is a minimal Noctalia v5+ native Luau plugin generated from the `layer` starter.

## Plugin

| Field | Value |
| --- | --- |
| ID | `acme/layer-demo` |
| Service | `controller` |
| Layer | `overlay` |

## Usage

Copy this directory to `$XDG_DATA_HOME/noctalia/plugins/layer-demo/`, or add a `path` source pointing at the parent repository. Then enable it in **Settings → Plugins** or with:

```sh
noctalia msg plugins enable acme/layer-demo
```

Show and hide the layer with `noctalia msg plugin acme/layer-demo:controller all show` (or `hide`). Layer entries need plugin API 36 or newer (Noctalia v5.4.0+).

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `label` | `string` | `Layer Demo` | Text the plugin shows. |

## Notes

- Set `plugin_api` to the *oldest required* feature level, not the latest advertised.
- Each entry runs in its own Luau VM; share values between entries with `noctalia.state`.
- Before publishing, add a `thumbnail.webp` and check this README against the catalog's rules.
- Static checks: `python3 /path/to/noctalia-plugin-development/scripts/validate_plugin.py .` and `noctalia plugins lint .`
- This plugin was scaffolded statically; verify it in a live Noctalia/Wayland session.
