#!/usr/bin/env bash
set -euo pipefail

for command in bat chezmoi codex direnv dysk eza fd fzf gh gitui hx jq just mise \
    rg starship tldr ug ugrep vibe ya yazi yq zoxide; do
    command -v "$command" >/dev/null
done

if command -v claude >/dev/null; then
    echo "claude should not be installed when installClaude=false" >&2
    exit 1
fi
