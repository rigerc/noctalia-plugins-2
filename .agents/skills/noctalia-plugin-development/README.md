# Noctalia Plugin Development — Advanced AI Skill

An installable, source-grounded skill for authoring native **Noctalia v5+** plugins using `plugin.toml` and isolated **Luau** entry scripts. Tracks upstream Noctalia `main` at commit `e0edd28` (2026-11-26), which declares plugin API levels **3–59**. Levels up to 53 ship in v5.5.0; 54–59 are unreleased.

## What is included

- `SKILL.md` — skill activation, architecture, step-by-step design/build/review instructions, non-negotiable rules, and validation checklist.
- `references/` — curated manifest, UI, runtime, compatibility, and publishing references; `source-docs/` holds copied plugin developer docs from the supplied source archive; `plugin-api.json` holds the exact API feature ledger.
- `scripts/scaffold.py` — scaffold generator for all seven entry kinds plus a combined widget + panel + service starter.
- `scripts/validate_plugin.py` — Python 3.11+ preflight checks for manifest/translation/entry errors and recognizable compatibility gates.
- `examples/` — generated sample plugins.
- `tests/` — offline regression tests for valid and invalid manifests.

## Install as an agent skill

Keep this directory intact (the root must contain `SKILL.md`). Copy `noctalia-plugin-development/` to a skill directory supported by your agent. For example:

```sh
# Codex user skill installation, when ~/.agents/skills is your configured discovery directory:
mkdir -p ~/.agents/skills
cp -a noctalia-plugin-development ~/.agents/skills/

# Claude Code's project-scoped skills convention:
mkdir -p .claude/skills
cp -a noctalia-plugin-development .claude/skills/
```

Agent products differ in their discovery paths; consult your agent's documentation if those directories are not used. Alternatively, attach `SKILL.md` and references directly to a coding assistant and ask it to follow the workflow.

## Run standalone tools

```sh
python3 scripts/scaffold.py --id acme/my-plugin --kind starter --output ./my-plugin
python3 scripts/validate_plugin.py ./my-plugin
python3 -m unittest discover -s tests -v

# Optional, on a supported running or installed Noctalia native build:
noctalia plugins lint ./my-plugin
```

**No Luau compilation or live Wayland/Noctalia runtime checks are possible using these scripts alone.** The provided static validator is deliberately heuristic; run the native linter and interactively test the plugin with a compatible host.

## Source and provenance

Copied from https://github.com/noctalia-dev/noctalia at commit `e0edd282b809dd77804f9a25039d7caeb7f01ccd` (`main`, 2026-11-26):

- `docs/user/plugins/development/*.mdx` → `references/source-docs/`
- `docs/plugin-api.json` → `references/plugin-api.json`

Release mapping and v5.5.0 behavior differences were checked against the `v5.5.0` tag (`src/scripting/plugin_api.h`, `src/scripting/ui/ui_tree_reconciler.cpp`). Upstream's ledger leaves levels 44–53 without a version even though v5.5.0 ships them; `references/compatibility.md` records the corrected mapping. The skill does not ship the C++ source.

To refresh: copy the same two paths from a newer upstream commit, regenerate the table in `references/compatibility.md`, update `RELEASED_MAX_API` in `scripts/validate_plugin.py` when a release ships, add validator gates for new levels, and rerun `python3 -m unittest discover -s tests`.

Official docs: https://docs.noctalia.dev/noctalia/plugins/development/

**Third-party tool:** This is an AI agent skill to help write Noctalia plugins. It is **not itself a Noctalia shell plugin** and should not be installed in Noctalia's plugins folder.
