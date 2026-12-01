#!/usr/bin/env bash
set -euo pipefail

state_dir="$HOME"
label_workspace=""
while (( $# )); do
    case "$1" in
        --state-dir) state_dir="$2" ;;
        --label-workspace) label_workspace="$2" ;;
        *) printf 'tools wrapper: unknown argument %s\n' "$1" >&2; exit 2 ;;
    esac
    shift 2
done

required_paths=(
    "${state_dir}/.codex"
    "${state_dir}/.claude"
)

missing=()
for path in "${required_paths[@]}"; do
    if [[ ! -d "$path" ]]; then
        missing+=("$path")
    fi
done

if (( ${#missing[@]} > 0 )); then
    {
        echo "tools wrapper: required host directories are missing:"
        printf '  - %s\n' "${missing[@]}"
        echo "Create them or remove the corresponding mount before launching this wrapper."
    } >&2
    exit 1
fi

if [[ ! -S "${SSH_AUTH_SOCK:-}" ]]; then
    echo "tools wrapper: SSH_AUTH_SOCK must point to a host SSH agent socket." >&2
    exit 1
fi

(umask 077; mkdir -p "${state_dir}/.vibe")

# Seed the directory-mounted config once so Claude can replace it atomically.
legacy_config="${state_dir}/.claude.json"
claude_config="${state_dir}/.claude/.claude.json"
if [[ -f "$legacy_config" && ! -e "$claude_config" ]]; then
    staged_config="$(mktemp "${claude_config}.XXXXXX")"
    trap 'rm -f "$staged_config"' EXIT
    cat "$legacy_config" > "$staged_config"
    if ! ln "$staged_config" "$claude_config" 2>/dev/null && [[ ! -f "$claude_config" ]]; then
        echo "tools wrapper: could not initialize ${claude_config}." >&2
        exit 1
    fi
fi

if [[ -n "$label_workspace" ]]; then
    workspace_path="$(realpath -- "$label_workspace")"
    host_home_path="$(realpath -- "$HOME")"
    if [[ "$workspace_path" == / || "$host_home_path" == "$workspace_path" || "$host_home_path" == "$workspace_path/"* ]]; then
        echo 'tools wrapper: open a project directory before labeling the workspace.' >&2
        exit 1
    fi
    chcon -R -h -P -t container_file_t -- "$workspace_path" \
        "${required_paths[@]}" "${state_dir}/.vibe"
    chcon -t container_file_t -- "$SSH_AUTH_SOCK"
fi
