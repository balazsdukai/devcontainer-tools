#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
wrapper_root="$repo_root/examples/wrappers"
projects="$repo_root/test/tools/wrapper-projects"
engine="${1:?Usage: test-wrapper-rebuilds.sh docker|podman [rust|cpp|python|javascript]}"
shift
if (( $# == 0 )); then
    set -- rust cpp python javascript
fi
for language in "$@"; do
    case "$language" in rust|cpp|python|javascript) ;; *) printf 'Unsupported language %s\n' "$language" >&2; exit 2 ;; esac
done

cli_engine="$engine"
case "$engine" in
    docker) docker info >/dev/null ;;
    podman)
        test "$(podman info --format '{{.Host.Security.Rootless}}')" = true
        cli_engine="$wrapper_root/scripts/podman-confined"
        ;;
    *) printf 'Unsupported container engine %s\n' "$engine" >&2; exit 2 ;;
esac

selinux_flags=()
if [[ "${REQUIRE_SELINUX:-0}" == 1 ]]; then
    test "$(getenforce)" = Enforcing
    selinux_flags=(--selinux)
    if [[ "$engine" == docker ]]; then
        docker info --format '{{json .SecurityOptions}}' | jq -e 'any(.[]; . == "name=selinux")' >/dev/null
    else
        test "$(podman info --format '{{.Host.Security.SELinuxEnabled}}')" = true
    fi
fi

fixture="$(mktemp -d)"
agent_pid=""
trap 'if [[ -n "$agent_pid" ]]; then kill "$agent_pid" 2>/dev/null || true; fi; rm -rf -- "$fixture"' EXIT
cp -a "$wrapper_root/scripts" "$fixture/scripts"
mkdir -p "$fixture/state/.codex" "$fixture/state/.claude"
mkdir -m 0700 "$fixture/agent"
export SSH_AUTH_SOCK="$fixture/agent/socket"
export GH_TOKEN="devcontainer-tools-test-token"
ssh-agent -D -a "$SSH_AUTH_SOCK" > "$fixture/agent/log" 2>&1 &
agent_pid=$!
for (( attempt = 0; attempt < 50; attempt++ )); do
    [[ ! -S "$SSH_AUTH_SOCK" ]] || break
    sleep 0.1
done
test -S "$SSH_AUTH_SOCK"
ssh-keygen -q -t ed25519 -N '' -f "$fixture/agent/key"
ssh-add "$fixture/agent/key"
agent_fingerprint="$(ssh-keygen -lf "$fixture/agent/key.pub" | awk '{print $2}')"

test_wrapper() (
    language="$1"
    workspace="$fixture/$language"
    fixture_label="devcontainer-tools.integration=${fixture##*/}-$language"
    container_flags=(--docker-path "$cli_engine" --workspace-folder "$workspace" --id-label "$fixture_label")
    # shellcheck disable=SC2329
    cleanup_wrapper() {
        local id
        while IFS= read -r id; do
            "$engine" rm -f "$id" || true
        done < <("$engine" ps -aq --filter "label=$fixture_label")
        while IFS= read -r id; do
            "$engine" image rm -f "$id" || true
        done < <("$engine" images -q --filter "label=$fixture_label" | sort -u)
    }
    trap cleanup_wrapper EXIT

    echo "Testing $language on $engine"
    mkdir -p "$workspace/.devcontainer" "$workspace/.build-cache"
    bash "$projects/prepare.sh" "$language" "$workspace"
    printf '{"seed":"from-host"}\n' > "$fixture/state/.claude.json"
    rm -f "$fixture/state/.claude/.claude.json"
    printf 'host-to-container\n' > "$workspace/host-message"
    cp -a "$repo_root/src/tools" "$workspace/.devcontainer/tools"

    base_config="$workspace/.devcontainer/base.json"
    python3 "$wrapper_root/scripts/configure-linux.py" "$wrapper_root/$language/devcontainer.json" \
        --engine "$engine" "${selinux_flags[@]}" --state-dir "$fixture/state" > "$base_config"
    base_image="$(jq -r '.image' "$base_config")"
    container_user="$(jq -r '.containerUser' "$base_config")"

    dockerfile_base="$fixture/Dockerfile.$language"
    cat > "$dockerfile_base" <<EOF
FROM $base_image
EOF
    if [[ "$language" == cpp ]]; then
        cat >> "$dockerfile_base" <<EOF
USER root
RUN apt-get update && apt-get install -y --no-install-recommends ccache && rm -rf /var/lib/apt/lists/*
USER $container_user
EOF
    fi

    up_flags=()
    if [[ "$engine" == podman ]]; then
        up_flags=(--buildkit never)
    fi
    previous_id=""
    previous_image=""
    for phase in cold warm; do
        echo "$language on $engine ($phase cache)"
        dockerfile="$workspace/.devcontainer/Dockerfile"
        cp "$dockerfile_base" "$dockerfile"
        printf 'LABEL %s devcontainer-tools.generation=%s\n' "$fixture_label" "$phase" >> "$dockerfile"
        jq 'del(.image) | .features = {"./tools": {}} | .build = {dockerfile: "Dockerfile"}' "$base_config" \
            > "$workspace/.devcontainer/devcontainer.json"
        devcontainer up "${container_flags[@]}" "${up_flags[@]}" --remove-existing-container \
            > "$fixture/up.json"
        container_id="$(jq -er '.containerId' "$fixture/up.json")"
        image_id="$("$engine" inspect --format '{{.Image}}' "$container_id")"
        if [[ "$container_id" == "$previous_id" || "$image_id" == "$previous_image" ]]; then
            echo 'The rebuild must create a new container and image.' >&2
            exit 1
        fi
        test "$("$engine" image inspect --format '{{index .Config.Labels "devcontainer-tools.generation"}}' "$image_id")" = "$phase"
        if [[ -n "$previous_id" ]] && "$engine" inspect "$previous_id" >/dev/null 2>&1; then
            echo 'Previous container still exists.' >&2
            exit 1
        fi
        previous_id="$container_id"
        previous_image="$image_id"

        # The shell inside the container expands these variables.
        # shellcheck disable=SC2016
        devcontainer exec "${container_flags[@]}" bash -euc '
            test "$(id -un)" = "$1"
            test "$(id -u)" -ne 0
            test "$HOME" = "$TOOLS_CONTAINER_HOME"
            test "$GH_TOKEN" = devcontainer-tools-test-token
            test "$(cat host-message)" = host-to-container
            if [[ "$3" == warm ]]; then
                test "$(cat container-message)" = cold
            fi
            printf "%s\n" "$3" > container-message
            codex --version
            test "$CLAUDE_CONFIG_DIR" = "$HOME/.claude"
            for path in .codex .claude .vibe; do
                if [[ "$3" == warm ]]; then
                    test "$(cat "$HOME/$path/integration-state")" = cold
                fi
                printf "%s\n" "$3" > "$HOME/$path/integration-state"
            done
            if [[ "$3" == cold ]]; then
                jq -e ".seed == \"from-host\"" "$CLAUDE_CONFIG_DIR/.claude.json" >/dev/null
                printf "{}\n" > "$CLAUDE_CONFIG_DIR/.claude.json.tmp"
                mv "$CLAUDE_CONFIG_DIR/.claude.json.tmp" "$CLAUDE_CONFIG_DIR/.claude.json"
            else
                test "$(cat "$CLAUDE_CONFIG_DIR/.claude.json")" = "{}"
            fi
            test -S "$SSH_AUTH_SOCK"
            if [[ "$4" == 1 ]]; then
                grep -aq ":container_t:" /proc/self/attr/current
                if keys="$(LC_ALL=C ssh-add -l 2>&1)"; then
                    grep -Fq "$5" <<< "$keys"
                else
                    grep -Fq "Permission denied" <<< "$keys"
                    echo "SELinux denied access to the host SSH agent."
                fi
            else
                ssh-add -l | grep -F "$5"
            fi
            bash build.sh "$2" "$3"
        ' bash "$container_user" "$language" "$phase" "${REQUIRE_SELINUX:-0}" "$agent_fingerprint"
        test "$(cat "$workspace/container-message")" = "$phase"
        test "$(stat -c '%u:%g' "$workspace/container-message")" = "$(id -u):$(id -g)"
        for path in .codex .claude .vibe; do
            test "$(cat "$fixture/state/$path/integration-state")" = "$phase"
        done
        cache_file="$(find "$workspace/.build-cache" -type f -print -quit)"
        test -n "$cache_file"
        test "$(stat -c '%u:%g' "$cache_file")" = "$(id -u):$(id -g)"
    done
    echo "Verified $language rebuild and host cache on $engine"
)

for language in "$@"; do
    test_wrapper "$language"
done
