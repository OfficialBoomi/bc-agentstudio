# Exporting and importing an agent

Use export/import to copy an agent, together with its tools and sources, into another account or environment, or to duplicate it.

- `agent export <agent-id> --out <dir>` saves the agent's current definition as `<dir>/<agent-id>.zip` and extracts it into `<dir>/<agent-id>/`: a YAML configuration and a PDF documentation file. Add `--package <package-id>` to export that package's snapshot instead; it is unaffected by later edits to the agent. A package export's `metadata.package` includes the packager's email (`created_by`). Export to a folder under `active-development/`. Needs `AGENT_VIEW`.
- The YAML holds no IDs. Its `agents[]` tasks reference tools by `unique_name`. The full tool definitions sit under `tools:`, and MCP-server sources under `sources:`, each grouped by type; a source lists its MCP tools by `unique_name`. Integration tools are exported without their environment, runtime (atom), and process. Each entry carries a generated `IMPLEMENTATION REQUIREMENTS` comment, but it is incomplete: an Integration tool's comment names only the process, and an MCP source's says no changes are needed. Follow the activation table below instead.
- `agent import --file <config.yaml>` takes the extracted YAML, not the ZIP. A rejected file creates nothing. Needs `AGENT_CREATE`. To import into another account or region, point `.env` at the target account first.
- Import creates a **new** agent with its tools and sources, and never overwrites an existing agent, tool, or source. Every tool and MCP-server source is a **new copy**, even when an identical one already exists in the account, and re-importing the same YAML produces another duplicate. Display names are kept as-is, so several agents, tools, and sources can share one name; the server assigns fresh IDs and `unique_name`s.
- Track the imported agent by the IDs in the response's `data`: `agents[]`, `tools[]` (`tool_id` + `tool_type` objects), and `sources[]` (bare source IDs).

**Activating an imported agent.** Imported tools are not `ACTIVE`, so `package-create` fails (`"N tool(s) remain inactive."`) until each tool in `data.tools[]` is activated by its type:

| `tool_type` | Arrives as | Activate with |
|---|---|---|
| `Prompt`, `OpenAPI` | `DRAFT` | `tool install` |
| `Integration` | `DRAFT`, with an empty `environment_id`, `atom_id`, and `process_id` | `tool update` with the target environment, runtime, and process (see **Authoring tools** in SKILL.md), then `tool install`. Install before that fails: `No value was provided for the required field(s): (Integration Environment, Runtime, Process)` |
| `MCP` | `STALE`, as is its new source | `source update <source-id>` on the new source from `data.sources[]`, with a full body (`name`, `description`, `url`, `transport_type`) and no `tools`. This refreshes the source and its tools to `ACTIVE`. `tool install` does not accept MCP tools |

**Credentials are not exported.** Secret values in tool configurations are blanked in the YAML (e.g. a `token_auth` `value` becomes `''`; the header `key` is kept). `platform_jwt` holds no secret and works unchanged after import.

An imported tool with a blanked credential still installs, packages, deploys, and runs without any error; it simply sends no credential (a `token_auth` tool sends no `Authorization` header). `tool get` reads the same for the blanked copy as for the original, so nothing signals that the credential is missing. Before deploying an imported agent, have the user re-enter every secret-bearing credential on the imported tools in the Boomi console (see **Authenticating sources and tools** in SKILL.md).
