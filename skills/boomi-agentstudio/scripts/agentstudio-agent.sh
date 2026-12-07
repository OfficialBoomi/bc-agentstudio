#!/usr/bin/env bash
# Agentstudio agent operations (Design API).

source "$(dirname "$0")/agentstudio-common.sh"

AGENTSTUDIO_AGENT_STATUSES="DRAFT ACTIVE DISABLED DELETED"

usage() {
  cat <<'EOF'
Usage: agentstudio-agent.sh <subcommand> [args]

Subcommands:
  list [--search <text>] [--status DRAFT|ACTIVE|DISABLED|DELETED] [--has-active-deployments]
       [--page <n>] [--page-size <1-100>] [--sort-by <field>] [--sort-order asc|desc]
  get <agent-id>
  create --body <file.json>            POST the JSON file verbatim
  update <agent-id> --body <file.json> PUT the JSON file verbatim
  export <agent-id> [--package <package-id>] --out <dir>
                                       Save the export ZIP to <dir> and unzip it there
  import --file <config.yaml>          Create a new agent from an exported YAML

export writes <dir>/<agent-id>.zip (or <agent-id>-<package-id>.zip with
--package, exporting that package's snapshot instead of the current definition),
extracts it into a same-named folder beside the ZIP when `unzip` is available,
and prints the file paths.

import always creates a new agent (and its tools and sources); it never
overwrites one. Prints the response with the new agent, tool, and source IDs.

--status is case-insensitive. --has-active-deployments filters to agents that
have at least one active deployment.

get returns the agent with its deployments[] inline — read deployment_id there
to invoke the agent with agentstudio-session.sh.

create/update bodies require `objective`; omit server-assigned read-only fields
(id, created_on, last_updated_on, unique_name, deployments, packages_count,
installed_on) when mirroring a fetched agent.

Reads BOOMI_* and AGENTSTUDIO_DESIGN_URL from .env.
EOF
}
[[ -z "${1:-}" ]] && { usage; exit 0; }
help_requested "$@"

sub="$1"; shift

load_env
require_env BOOMI_USERNAME BOOMI_API_TOKEN BOOMI_ACCOUNT_ID AGENTSTUDIO_DESIGN_URL
require_tools curl

case "$sub" in
  list)
    search=""; status=""; has_active=""; page=""; page_size=""; sort_by=""; sort_order=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --search)                  search="$2"; shift 2;;
        --status)                  status="$2"; shift 2;;
        --has-active-deployments)  has_active=1; shift;;
        --page)                    page="$2"; shift 2;;
        --page-size)               page_size="$2"; shift 2;;
        --sort-by)                 sort_by="$2"; shift 2;;
        --sort-order)              sort_order="$2"; shift 2;;
        *) echo "Unknown arg: $1" >&2; exit 1;;
      esac
    done
    if [[ -n "$status" ]]; then
      status="$(normalize_enum "$status" $AGENTSTUDIO_AGENT_STATUSES)" || {
        echo "ERROR: unknown --status; expected one of: ${AGENTSTUDIO_AGENT_STATUSES}." >&2
        exit 1
      }
    fi
    paging="$(agentstudio_paging_query "$page" "$page_size" "$sort_by" "$sort_order")" || exit 1
    q=""
    [[ -n "$search" ]]     && q+="${q:+&}search_term=$(urlencode "$search")"
    [[ -n "$status" ]]     && q+="${q:+&}agent_status=${status}"
    [[ -n "$has_active" ]] && q+="${q:+&}has_active_deployments=true"
    [[ -n "$paging" ]]     && q+="${q:+&}${paging}"
    url="$(agentstudio_design_url "agents")"
    [[ -n "$q" ]] && url+="?${q}"
    agentstudio_api -H "Accept: application/json" "$url"
    ;;
  get)
    [[ -z "${1:-}" ]] && { echo "Need <agent-id>" >&2; exit 1; }
    agentstudio_api -H "Accept: application/json" "$(agentstudio_design_url "agents/$1")"
    ;;
  create)
    body=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --body) body="$2"; shift 2;;
        *) echo "Unknown arg: $1" >&2; exit 1;;
      esac
    done
    [[ -z "$body" || ! -f "$body" ]] && { echo "Need --body <file.json>" >&2; exit 1; }
    op="agent-create"
    agentstudio_api -X POST -H "Content-Type: application/json" -H "Accept: application/json" \
      --data-binary "@$body" "$(agentstudio_design_url "agents")"
    ;;
  update)
    id=""; body=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --body) body="$2"; shift 2;;
        -*) echo "Unknown arg: $1" >&2; exit 1;;
        *) id="$1"; shift;;
      esac
    done
    [[ -z "$id" ]] && { echo "Need <agent-id>" >&2; exit 1; }
    [[ -z "$body" || ! -f "$body" ]] && { echo "Need --body <file.json>" >&2; exit 1; }
    op="agent-update"
    agentstudio_api -X PUT -H "Content-Type: application/json" -H "Accept: application/json" \
      --data-binary "@$body" "$(agentstudio_design_url "agents/${id}")"
    ;;
  export)
    id=""; package=""; out=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --package) package="$2"; shift 2;;
        --out)     out="$2"; shift 2;;
        -*) echo "Unknown arg: $1" >&2; exit 1;;
        *) id="$1"; shift;;
      esac
    done
    [[ -z "$id" ]] && { echo "Need <agent-id>" >&2; exit 1; }
    [[ -z "$out" ]] && { echo "Need --out <dir>" >&2; exit 1; }
    if [[ -n "$package" ]]; then
      endpoint="agents/${id}/packages/${package}/export"; zip_path="${out%/}/${id}-${package}.zip"
    else
      endpoint="agents/${id}/export"; zip_path="${out%/}/${id}.zip"
    fi
    op="agent-export"
    download="$_AGENTSTUDIO_TMPDIR/export.zip"
    AGENTSTUDIO_RESPONSE_FILE="$download"
    agentstudio_api -X POST -H "Accept: application/zip, application/json" \
      "$(agentstudio_design_url "$endpoint")"
    AGENTSTUDIO_RESPONSE_FILE=""
    # Errors can arrive as JSON, even on a 2xx.
    if (( RESPONSE_CODE < 200 || RESPONSE_CODE >= 300 )) || [[ "$(head -c 2 "$download")" != "PK" ]]; then
      RESPONSE_BODY="$(cat "$download")"
      log_activity "$op" "fail" "$RESPONSE_CODE"
      fail_http
    fi
    mkdir -p "$out"
    mv "$download" "$zip_path"
    log_activity "$op" "success" "$RESPONSE_CODE"
    echo "$zip_path"
    if command -v unzip &>/dev/null; then
      unzip -o -q "$zip_path" -d "${zip_path%.zip}"
      unzip -Z1 "$zip_path" | while IFS= read -r f; do echo "${zip_path%.zip}/$f"; done
    else
      echo "NOTE: unzip not found; extract $zip_path to reach the YAML for import." >&2
    fi
    exit 0
    ;;
  import)
    file=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --file) file="$2"; shift 2;;
        *) echo "Unknown arg: $1" >&2; exit 1;;
      esac
    done
    [[ -z "$file" ]] && { echo "Need --file <config.yaml>" >&2; exit 1; }
    [[ -f "$file" ]] || { echo "ERROR: file not found: $file" >&2; exit 1; }
    case "$file" in
      *.zip) echo "ERROR: pass the YAML extracted from the export ZIP, not the ZIP." >&2; exit 1;;
      *\"*|*\\*) echo "ERROR: --file path must not contain a double quote or backslash." >&2; exit 1;;
    esac
    op="agent-import"
    agentstudio_api -X POST -H "Accept: application/json" \
      -F "import_config=@\"${file}\"" "$(agentstudio_design_url "agents/import")"
    # Import errors can arrive on a 2xx.
    if [[ "$RESPONSE_BODY" =~ ^[[:space:]]*\{[[:space:]]*\"success\"[[:space:]]*:[[:space:]]*false ]]; then
      log_activity "$op" "fail" "$RESPONSE_CODE"
      fail_http
    fi
    ;;
  *) usage >&2; exit 1;;
esac

if (( RESPONSE_CODE < 200 || RESPONSE_CODE >= 300 )); then
  [[ -n "${op:-}" ]] && log_activity "$op" "fail" "$RESPONSE_CODE"
  fail_http
fi
[[ -n "${op:-}" ]] && log_activity "$op" "success" "$RESPONSE_CODE"
echo "$RESPONSE_BODY"
