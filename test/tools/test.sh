#!/usr/bin/env bash
set -euo pipefail

for command in bat chezmoi claude codex direnv dysk eza fd fzf gh git gitui hx jq just \
    mise node npm rg starship tldr ug ugrep vibe ya yazi yq zoxide; do
    "$command" --version
done

ssh -V
test "$(tput -T xterm-ghostty colors)" = 256
test "$(tput -T xterm-256color colors)" = 256
hx --health >/dev/null
codex login status --help >/dev/null
claude auth status --help >/dev/null
gh auth status --help >/dev/null
vibe config schema | jq -e 'type == "object"' >/dev/null
direnv hook bash | bash -n
mise activate bash | bash -n
starship init bash | bash -n
zoxide init bash | bash -n
