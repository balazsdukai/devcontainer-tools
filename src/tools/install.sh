#!/usr/bin/env bash
set -euo pipefail

INSTALL_CLAUDE="${INSTALLCLAUDE:-true}"

if [[ ! -r /etc/os-release ]]; then
    echo "tools: /etc/os-release is required" >&2
    exit 1
fi

# shellcheck disable=SC1091
. /etc/os-release

case " ${ID:-} ${ID_LIKE:-} " in
    *" debian "*|*" ubuntu "*)
        ;;
    *)
        echo "tools: only Debian and Ubuntu based images are supported in v1" >&2
        exit 1
        ;;
esac

export DEBIAN_FRONTEND=noninteractive

curl_with_retry() {
    local attempt=1

    while ((attempt <= 5)); do
        if curl -fsSL "$@"; then
            return 0
        fi
        if ((attempt == 5)); then
            return 1
        fi
        sleep "$((attempt * 2))"
        attempt=$((attempt + 1))
    done
}

apt-get update
apt-get install -y --no-install-recommends \
    bash-completion \
    bat \
    ca-certificates \
    curl \
    fd-find \
    fzf \
    git \
    gnupg \
    jq \
    less \
    ncurses-bin \
    openssh-client \
    procps \
    ripgrep \
    tar \
    unzip \
    ugrep \
    xz-utils
rm -rf /var/lib/apt/lists/*

if ! infocmp -A /usr/share/terminfo xterm-ghostty >/dev/null 2>&1; then
    terminfo_source="$(dirname "${BASH_SOURCE[0]}")/terminfo"
    tic -x -o /usr/share/terminfo "$terminfo_source/ghostty.terminfo"
    install -Dm0644 "$terminfo_source/LICENSE" /usr/local/share/doc/devcontainer-tools/ghostty-terminfo.LICENSE
fi

install_nodejs() {
    local node_major="26"
    local keyring="/usr/share/keyrings/nodesource.gpg"
    local sources_list="/etc/apt/sources.list.d/nodesource.list"

    rm -f "$keyring"
    curl_with_retry "https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key" |
        gpg --dearmor -o "$keyring"
    chmod 0644 "$keyring"

    echo "deb [signed-by=${keyring}] https://deb.nodesource.com/node_${node_major}.x nodistro main" >"$sources_list"

    apt-get update
    apt-get install -y --no-install-recommends nodejs
    rm -rf /var/lib/apt/lists/*
}

install_nodejs

if ! command -v bat >/dev/null && command -v batcat >/dev/null; then
    ln -s "$(command -v batcat)" /usr/local/bin/bat
fi

if ! command -v fd >/dev/null && command -v fdfind >/dev/null; then
    ln -s "$(command -v fdfind)" /usr/local/bin/fd
fi

architecture="$(dpkg --print-architecture)"
tool_versions="$(dirname "${BASH_SOURCE[0]}")/tool-versions.json"

case "$architecture" in
    amd64)
        asset_arch="x86_64"
        eza_target="x86_64-unknown-linux-musl"
        mise_arch="x64"
        ;;
    arm64)
        asset_arch="aarch64"
        eza_target="aarch64-unknown-linux-gnu"
        mise_arch="arm64"
        ;;
    *)
        echo "tools: unsupported architecture: $architecture" >&2
        exit 1
        ;;
esac

tmp_dir="$(mktemp -d)"
cleanup() {
    rm -rf "$tmp_dir"
}
trap cleanup EXIT

download_github_release_asset() {
    local repo="$1"
    local version="$2"
    local asset="$3"
    local destination="$4"

    curl_with_retry -o "$destination" "https://github.com/${repo}/releases/download/${version}/${asset}"
}

github_version() {
    jq -r --arg repository "$1" '.github[$repository] // error("missing version for \($repository)")' "$tool_versions"
}

npm_version() {
    jq -r --arg package "$1" '.npm[$package] // empty' "$tool_versions"
}

install_executable_from_tree() {
    local tree="$1"
    local executable="$2"
    local source

    source="$(find "$tree" -type f -name "$executable" -perm /111 -print -quit)"
    if [[ -z "$source" ]]; then
        echo "tools: could not find executable ${executable} under ${tree}" >&2
        exit 1
    fi

    install -m 0755 "$source" "/usr/local/bin/${executable}"
}

extract_github_tarball() {
    local repo="$1" version="$2" asset="$3" tree="$4"

    mkdir -p "$tree"
    download_github_release_asset "$repo" "$version" "$asset" "$tree/archive.tar.gz"
    tar -xzf "$tree/archive.tar.gz" -C "$tree"
}

install_github_tarball() {
    local repo="$1" version="$2" asset="$3" executable="$4"
    local tree="$tmp_dir/$executable"

    extract_github_tarball "$repo" "$version" "$asset" "$tree"
    install_executable_from_tree "$tree" "$executable"
}

install_github_binary() {
    local repo="$1" version="$2" asset="$3" executable="$4"

    download_github_release_asset "$repo" "$version" "$asset" "$tmp_dir/$executable"
    install -m 0755 "$tmp_dir/$executable" "/usr/local/bin/$executable"
}

yq_version="$(github_version mikefarah/yq)"
install_github_binary "mikefarah/yq" "$yq_version" "yq_linux_${architecture}" yq

gh_version="$(github_version cli/cli)"
install_github_tarball "cli/cli" "$gh_version" "gh_${gh_version#v}_linux_${architecture}.tar.gz" gh

gitui_version="$(github_version gitui-org/gitui)"
install_github_tarball "gitui-org/gitui" "$gitui_version" "gitui-linux-${asset_arch}.tar.gz" gitui

# Yazi's GNU builds require a newer glibc than Debian Bookworm provides.
yazi_version="$(github_version sxyazi/yazi)"
download_github_release_asset "sxyazi/yazi" "$yazi_version" "yazi-${asset_arch}-unknown-linux-musl.zip" "$tmp_dir/yazi.zip"
mkdir -p "$tmp_dir/yazi"
unzip -q "$tmp_dir/yazi.zip" -d "$tmp_dir/yazi"
install_executable_from_tree "$tmp_dir/yazi" yazi
install_executable_from_tree "$tmp_dir/yazi" ya

helix_version="$(github_version helix-editor/helix)"
download_github_release_asset "helix-editor/helix" "$helix_version" "helix-${helix_version#v}-${asset_arch}-linux.tar.xz" "$tmp_dir/helix.tar.xz"
mkdir -p "$tmp_dir/helix" /usr/local/lib/helix
tar -xJf "$tmp_dir/helix.tar.xz" -C "$tmp_dir/helix"
install_executable_from_tree "$tmp_dir/helix" hx
mv /usr/local/bin/hx /usr/local/lib/helix/hx
helix_runtime="$(find "$tmp_dir/helix" -type d -name runtime -print -quit)"
if [[ -z "$helix_runtime" ]]; then
    echo "tools: could not find helix runtime directory" >&2
    exit 1
fi
rm -rf /usr/local/lib/helix/runtime
cp -a "$helix_runtime" /usr/local/lib/helix/runtime
cat >/usr/local/bin/hx <<'EOF'
#!/usr/bin/env bash
export HELIX_RUNTIME="${HELIX_RUNTIME:-/usr/local/lib/helix/runtime}"
exec /usr/local/lib/helix/hx "$@"
EOF
chmod 0755 /usr/local/bin/hx

just_version="$(github_version casey/just)"
install_github_tarball "casey/just" "$just_version" "just-${just_version#v}-${asset_arch}-unknown-linux-musl.tar.gz" just

chezmoi_version="$(github_version twpayne/chezmoi)"
install_github_tarball "twpayne/chezmoi" "$chezmoi_version" "chezmoi_${chezmoi_version#v}_linux_${architecture}.tar.gz" chezmoi

direnv_version="$(github_version direnv/direnv)"
install_github_binary "direnv/direnv" "$direnv_version" "direnv.linux-${architecture}" direnv

dysk_version="$(github_version Canop/dysk)"
install_github_tarball "Canop/dysk" "$dysk_version" "dysk-${dysk_version}-${asset_arch}-unknown-linux-musl.tar.gz" dysk

eza_version="$(github_version eza-community/eza)"
install_github_tarball "eza-community/eza" "$eza_version" "eza_${eza_target}.tar.gz" eza

mise_version="$(github_version jdx/mise)"
install_github_binary "jdx/mise" "$mise_version" "mise-${mise_version}-linux-${mise_arch}-musl" mise

starship_version="$(github_version starship/starship)"
install_github_tarball "starship/starship" "$starship_version" "starship-${asset_arch}-unknown-linux-musl.tar.gz" starship

tealdeer_version="$(github_version tealdeer-rs/tealdeer)"
install_github_binary "tealdeer-rs/tealdeer" "$tealdeer_version" "tealdeer-linux-${asset_arch}-musl" tldr

zoxide_version="$(github_version ajeetdsouza/zoxide)"
install_github_tarball "ajeetdsouza/zoxide" "$zoxide_version" "zoxide-${zoxide_version#v}-${asset_arch}-unknown-linux-musl.tar.gz" zoxide

export npm_config_cache="$tmp_dir/npm-cache"
codex_version="$(npm_version @openai/codex)"
claude_version="$(npm_version @anthropic-ai/claude-code)"
if [[ -n "$codex_version" ]]; then
    npm install --global "@openai/codex@${codex_version}"
else
    npm install --global @openai/codex
fi

uv_version="$(github_version astral-sh/uv)"
uv_target="${asset_arch}-unknown-linux-gnu"
extract_github_tarball "astral-sh/uv" "$uv_version" "uv-${uv_target}.tar.gz" "$tmp_dir/uv"
vibe_version="$(jq -r '.pypi["mistral-vibe"] // error("missing version for mistral-vibe")' "$tool_versions")"
UV_TOOL_DIR=/opt/mistral-vibe/tools \
    UV_TOOL_BIN_DIR=/usr/local/bin \
    UV_PYTHON_INSTALL_DIR=/opt/mistral-vibe/python \
    "$tmp_dir/uv/uv-${uv_target}/uv" --system-certs --no-cache tool install \
    --managed-python --python cpython-3.14 --no-build "mistral-vibe==${vibe_version}"

if [[ "$INSTALL_CLAUDE" == "true" ]]; then
    if [[ -n "$claude_version" ]]; then
        npm install --global --allow-scripts=@anthropic-ai/claude-code "@anthropic-ai/claude-code@${claude_version}"
    else
        npm install --global --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code
    fi
fi
