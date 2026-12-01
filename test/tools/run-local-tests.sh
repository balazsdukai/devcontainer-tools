#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
feature_root="${repo_root}/src/tools"
wrapper_root="${repo_root}/examples/wrappers"
feature_ref="ghcr.io/balazsdukai/devcontainer-tools/tools:1"

tmp_home="$(mktemp -d)"
trap 'rm -rf "$tmp_home"' EXIT

mkdir -p \
    "${tmp_home}/.codex" \
    "${tmp_home}/.claude"
ssh_socket="${tmp_home}/ssh-agent.sock"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$ssh_socket"

HOME="$tmp_home" SSH_AUTH_SOCK="$ssh_socket" "${wrapper_root}/scripts/validate-host-paths.sh"
test ! -e "${tmp_home}/.claude/.claude.json"
test -d "${tmp_home}/.vibe"

printf '{"legacy":true}' > "${tmp_home}/.claude.json"
HOME="$tmp_home" SSH_AUTH_SOCK="$ssh_socket" "${wrapper_root}/scripts/validate-host-paths.sh"
cmp "${tmp_home}/.claude.json" "${tmp_home}/.claude/.claude.json"

printf '{"updated":true}' > "${tmp_home}/.claude/.claude.json"
HOME="$tmp_home" SSH_AUTH_SOCK="$ssh_socket" "${wrapper_root}/scripts/validate-host-paths.sh"
test "$(cat "${tmp_home}/.claude/.claude.json")" = '{"updated":true}'
test "$(cat "${tmp_home}/.claude.json")" = '{"legacy":true}'

if HOME="$tmp_home" SSH_AUTH_SOCK= "${wrapper_root}/scripts/validate-host-paths.sh" 2>"${tmp_home}/missing.log"; then
    echo "wrapper validation should fail when the SSH agent socket is missing" >&2
    exit 1
fi
grep -F 'SSH_AUTH_SOCK' "${tmp_home}/missing.log" >/dev/null

rm -rf "${tmp_home}/.claude"
if HOME="$tmp_home" SSH_AUTH_SOCK="$ssh_socket" "${wrapper_root}/scripts/validate-host-paths.sh" 2>"${tmp_home}/missing.log"; then
    echo "wrapper validation should fail when a required path is missing" >&2
    exit 1
fi
grep -F "${tmp_home}/.claude" "${tmp_home}/missing.log" >/dev/null

for wrapper in rust python cpp javascript; do
    wrapper_user="vscode"
    if [[ "$wrapper" == "javascript" ]]; then
        wrapper_user="node"
    fi
    wrapper_home="/home/${wrapper_user}"
    wrapper_config="${wrapper_root}/${wrapper}/devcontainer.json"

    grep -F "\"${feature_ref}\"" "$wrapper_config" >/dev/null
    grep -F "\"remoteUser\": \"${wrapper_user}\"" "$wrapper_config" >/dev/null
    grep -F "\"containerUser\": \"${wrapper_user}\"" "$wrapper_config" >/dev/null
    grep -F "\"CLAUDE_CONFIG_DIR\": \"${wrapper_home}/.claude\"" "$wrapper_config" >/dev/null
    grep -F "\"TOOLS_CONTAINER_HOME\": \"${wrapper_home}\"" "$wrapper_config" >/dev/null
    for state_dir in .codex .claude .vibe; do
        grep -F "source=\${localEnv:HOME}/${state_dir},target=${wrapper_home}/${state_dir},type=bind" "$wrapper_config" >/dev/null
    done
    grep -F 'source=${localEnv:SSH_AUTH_SOCK},target=/ssh-agent,type=bind' "$wrapper_config" >/dev/null
    grep -F '"GH_TOKEN": "${localEnv:GH_TOKEN}"' "$wrapper_config" >/dev/null
done

if grep -R -F '.codex' "${feature_root}" >/dev/null; then
    echo "feature must not contain personal auth paths" >&2
    exit 1
fi

if grep -R -F '.claude' "${feature_root}" >/dev/null; then
    echo "feature must not contain personal auth paths" >&2
    exit 1
fi

if grep -R -F '.vibe' "${feature_root}" >/dev/null; then
    echo "feature must not contain personal auth paths" >&2
    exit 1
fi

echo "local tools checks passed"

python3 "${repo_root}/test/tools/test_update_versions.py"
python3 "${repo_root}/test/tools/test_version_report.py"
