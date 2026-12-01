# Dev Container Tools

Reusable Dev Container Features for personal workflow tooling that should sit
above project-specific devcontainers without becoming part of them.

## `tools`

`tools` installs reusable tools only:

- Codex
- Claude Code by default
- Mistral Vibe
- GitUI
- Yazi
- Helix
- GitHub CLI
- `just`
- `fd`
- `bat`
- `jq`
- `yq`
- `ripgrep`
- `ugrep`
- `fzf`
- `chezmoi`
- `direnv`
- `dysk`
- `eza`
- `mise`
- `starship`
- tealdeer (`tldr`)
- `zoxide`
- small shell conveniences such as `less`, `procps`, and `bash-completion`
- the `xterm-ghostty` terminfo entry for Ghostty sessions

It uses Node.js 26 LTS for Codex and Claude Code. Vibe uses a managed Python
3.14 environment under `/opt/mistral-vibe`. Project runtimes and dependencies
come from the project image or project configuration.

Personal auth and mutable state also stay outside the image. Mount them at
runtime from private wrappers or project-local devcontainer overrides so rebuilt
images never contain personal credentials.

## Use The Feature

Reference the published Feature from a devcontainer:

```jsonc
{
  "features": {
    "ghcr.io/balazsdukai/devcontainer-tools/tools:1": {}
  }
}
```

`installClaude` is the only v1 option:

```jsonc
{
  "features": {
    "ghcr.io/balazsdukai/devcontainer-tools/tools:1": {
      "installClaude": false
    }
  }
}
```

The Feature supports Debian and Ubuntu family images only in v1. The same
Feature can be used with Rust, Python, C++, and JavaScript base images. The
JavaScript wrapper uses Node.js 26 on Debian 13 (Trixie).

## Wrapper Contract

Wrappers mount these host paths read-write from `${localEnv:HOME}`:

- `~/.codex`
- `~/.claude`
- `~/.vibe`

Each wrapper sets `CLAUDE_CONFIG_DIR` to the mounted `~/.claude` directory.
On first launch, `validate-host-paths.sh` copies a legacy `~/.claude.json` to
`~/.claude/.claude.json` if the destination is missing. Claude Code can then
replace its state file atomically inside the mount, including during sign-in.
If the host still uses the legacy path, subsequent global settings changes on
the host and in the wrapper go to their respective files.

Wrappers also bind-mount the host SSH agent socket from
`${localEnv:SSH_AUTH_SOCK}` to `/ssh-agent` and set
`SSH_AUTH_SOCK=/ssh-agent` inside the container. This lets Git-over-SSH use the
host agent, including the Bitwarden SSH agent, without mounting the full host
home or copying private keys into the container.

The wrappers pass `GH_TOKEN` to GitHub CLI through `remoteEnv`. If you already
signed in to GitHub CLI on the host, export its token before starting JetBrains
or the devcontainer launcher.

```sh
export GH_TOKEN="$(gh auth token --hostname github.com)"
```

`gh` reads `GH_TOKEN` directly inside the container and prefers it over stored
credentials. This avoids storing a GitHub token as plaintext in
`~/.config/gh/hosts.yml`.

The examples use explicit mount targets under `/home/vscode` or, for the
JavaScript wrapper, `/home/node` because container environment variables are
not reliably expanded in mount targets. `TOOLS_CONTAINER_HOME` is set inside
the container for scripts and tools that need the effective home path at runtime.

Each wrapper runs `validate-host-paths.sh` before startup and reports missing
state directories or an invalid SSH agent socket. Create the state directories
with `mkdir -p ~/.codex ~/.claude` before first use. The helper creates
`~/.vibe` privately when needed. When adapting a wrapper to a project, point
`initializeCommand` at the helper relative to that workspace.

The devcontainer launcher must inherit `SSH_AUTH_SOCK` and `GH_TOKEN`;
otherwise `${localEnv:SSH_AUTH_SOCK}` and `${localEnv:GH_TOKEN}` expand to empty
values. If JetBrains or another launcher is started from the desktop without
that environment, start it from a shell that has the agent and token environment
or configure the variables at the desktop/session level.

Before launching a wrapper, verify the host sees the expected Bitwarden socket
and keys:

```sh
echo "$SSH_AUTH_SOCK"
ssh-add -l
```

Verify authentication inside the container.

```sh
codex login status
claude auth status --text
gh auth status
```

For a new Codex sign-in, enable device code login in your ChatGPT security
settings or workspace permissions, then run `codex login --device-auth` inside
the container. Set `cli_auth_credentials_store = "file"` in
`~/.codex/config.toml` to persist credentials in the mounted directory.
[Codex authentication](https://learn.chatgpt.com/docs/auth)

For a new Claude Code sign-in, run `claude auth login` inside a container built
with the default `installClaude` option.
[Claude Code authentication](https://code.claude.com/docs/en/authentication)

Run `vibe` to sign in or reuse credentials from the mounted `~/.vibe` directory.
Use `/whoami` in Vibe to check the active account and credential source.
[Mistral Vibe authentication](https://docs.mistral.ai/vibe/code/cli/api-keys-profiles)

Fresh containers may also need to trust GitHub's SSH host key before
noninteractive Git commands can connect. To accept it during a verification
command, run:

```sh
GIT_SSH_COMMAND="ssh -o StrictHostKeyChecking=accept-new" git ls-remote git@github.com:balazsdukai/devcontainer-tools.git HEAD
```

## Interactive shell setup

The Ghostty entry is installed system-wide in the container. Terminal programs
use the entry named by `TERM`, so Ghostty and Ptyxis can use the same image.

For interactive Bash, add your preferred hooks to `~/.bashrc`.

```bash
eval "$(direnv hook bash)"
eval "$(mise activate bash)"
eval "$(zoxide init bash)"
eval "$(starship init bash)"
```

Run `tldr --update` to populate tealdeer's cache.

## Layout

```text
src/tools/                                       # reusable Feature
test/tools/                                      # Feature checks
examples/wrappers/{rust,python,cpp,javascript}/  # private wrapper examples
examples/wrappers/scripts/                       # wrapper validation helpers
```

## Verification

```sh
./test/tools/run-local-tests.sh
./test/tools/test-wrapper-mounts.sh
```

The Dev Container CLI tests the Feature on Debian 13 (Trixie), Ubuntu 26.04 LTS,
and the Ubuntu 26.04 Dev Container base image. The Rust scenarios use Trixie and
check the default configuration and `installClaude: false`.

The monthly `Update stable tool versions` workflow checks the stable GitHub,
npm, and PyPI releases recorded in `src/tools/tool-versions.json`. When versions
change, it opens or updates a pull request and bumps the Feature patch version. The
merge publishes the new Feature version to GHCR and creates a matching GitHub
Release. Distro-provided tools continue to follow the stable repositories of
the Debian or Ubuntu base image.

### CI follow-ups

- [ ] Run Docker and rootless Podman on Ubuntu and on a booted Fedora VM. In
  both Fedora jobs, require SELinux to be enforcing and verify that the
  container process is confined by SELinux.
- [ ] Launch the Rust, C++, Python, and JavaScript wrappers through the Dev
  Container CLI with the `tools` Feature from the checkout. Exercise the
  wrappers' host initialization, engine-specific SELinux bind options, and
  non-root user mapping with a host UID/GID different from the image default.
  Verify workspace edits in both directions, host ownership of files created
  in the container, state-directory writes, and access to a disposable SSH
  agent.
- [ ] Build each fixture with empty host caches. Remove the container, rebuild
  the image, and check that the replacement has a new container ID and uses the
  same host cache directories. Check Cargo artifact reuse and an offline build,
  `ccache` hits after deleting C++ object files, a fresh Python environment
  installed from cached wheels, and `npm ci --offline` with a fresh dependency
  tree. Check reuse of the JavaScript build cache if the fixture uses one.
- [ ] Smoke-test **Mount Sources** in PyCharm, RustRover, and CLion. Edit a host
  workspace file from the IDE, rebuild, and build again with warm caches. Record
  the IDE version and engine for each result.
- [ ] Require passing CI checks for the commit being published to GHCR.
