#!/usr/bin/env bash
set -euo pipefail

tmp_home="$(mktemp -d)"
trap 'rm -rf "$tmp_home"' EXIT
container_cli="${CONTAINER_CLI:-}"

if [ -z "$container_cli" ]; then
    if command -v podman >/dev/null 2>&1; then
        container_cli="podman"
    else
        container_cli="docker"
    fi
fi
container_args=()
mount_relabel=""

if [ "$(basename "$container_cli")" = "podman" ]; then
    container_args+=(--userns=keep-id --user "$(id -u):$(id -g)")
    mount_relabel=",relabel=shared"
fi

mkdir -p \
    "${tmp_home}/.codex" \
    "${tmp_home}/.claude" \
    "${tmp_home}/.vibe"
printf '{}' > "${tmp_home}/.claude/.claude.json"

"$container_cli" run --rm \
    "${container_args[@]}" \
    --mount "type=bind,source=${tmp_home}/.codex,target=/home/tester/.codex${mount_relabel}" \
    --mount "type=bind,source=${tmp_home}/.claude,target=/home/tester/.claude${mount_relabel}" \
    --mount "type=bind,source=${tmp_home}/.vibe,target=/home/tester/.vibe${mount_relabel}" \
    --env CLAUDE_CONFIG_DIR=/home/tester/.claude \
    debian:bookworm-slim \
    bash -lc '
        test -d /home/tester/.codex
        test -d /home/tester/.claude
        test -d /home/tester/.vibe
        test -f "$CLAUDE_CONFIG_DIR/.claude.json"
        printf codex > /home/tester/.codex/state
        printf claude > /home/tester/.claude/state
        printf vibe > /home/tester/.vibe/state
        printf "{\"ok\":true}" > "$CLAUDE_CONFIG_DIR/.claude.json.tmp"
        mv "$CLAUDE_CONFIG_DIR/.claude.json.tmp" "$CLAUDE_CONFIG_DIR/.claude.json"
    '

test "$(cat "${tmp_home}/.codex/state")" = "codex"
test "$(cat "${tmp_home}/.claude/state")" = "claude"
test "$(cat "${tmp_home}/.vibe/state")" = "vibe"
test "$(cat "${tmp_home}/.claude/.claude.json")" = '{"ok":true}'
