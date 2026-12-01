#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
engine="${1:?Usage: run-fedora-vm.sh docker|podman [rust|cpp|python|javascript]}"
shift
case "$engine" in docker|podman) ;; *) exit 2 ;; esac
if (( $# == 0 )); then
    set -- rust cpp python javascript
fi
for language in "$@"; do
    case "$language" in rust|cpp|python|javascript) ;; *) exit 2 ;; esac
done

vm_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/var/tmp}}/devcontainer-fedora.XXXXXXXX")"
vm_pid=""
cleanup() {
    status=$?
    if [[ -n "$vm_pid" ]]; then
        kill "$vm_pid" 2>/dev/null || true
        wait "$vm_pid" 2>/dev/null || true
    fi
    if (( status != 0 )) && [[ -f "$vm_dir/console.log" ]]; then
        tail -n 100 "$vm_dir/console.log" >&2
    fi
    rm -rf -- "$vm_dir"
}
trap cleanup EXIT

image_name=Fedora-Cloud-Base-Generic-45-1.4.x86_64.qcow2
image_sha=50bdc5e70f6a24f540932d15411c1c6ae9fcfa40fb990d876d83c5cc823b2ad0
if [[ -n "${FEDORA_CLOUD_IMAGE:-}" ]]; then
    base_image="$(realpath -- "$FEDORA_CLOUD_IMAGE")"
else
    base_image="$vm_dir/$image_name"
    curl --fail --location --retry 4 --silent --show-error \
        "https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Cloud/x86_64/images/$image_name" \
        --output "$base_image"
fi
printf '%s  %s\n' "$image_sha" "$base_image" | sha256sum --check
qemu-img create -f qcow2 -F qcow2 -b "$base_image" "$vm_dir/root.qcow2" 35G

ssh-keygen -q -t ed25519 -N '' -f "$vm_dir/key"
mkdir "$vm_dir/seed"
printf 'instance-id: devcontainer-tools-ci\nlocal-hostname: devcontainer-tools-ci\n' > "$vm_dir/seed/meta-data"
cat > "$vm_dir/seed/user-data" <<EOF
#cloud-config
users:
  - name: ci
    uid: 2000
    groups: [wheel]
    shell: /bin/bash
    sudo: ['ALL=(ALL) NOPASSWD:ALL']
    ssh_authorized_keys:
      - $(cat "$vm_dir/key.pub")
ssh_pwauth: false
EOF
xorriso -as mkisofs -quiet -volid cidata -joliet -rock -output "$vm_dir/seed.iso" "$vm_dir/seed"

accelerator=(-accel 'tcg,thread=multi')
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    accelerator=(-accel kvm "${accelerator[@]}")
fi
ssh_port="${FEDORA_SSH_PORT:-2222}"
qemu-system-x86_64 "${accelerator[@]}" -cpu max -smp 2 -m 4096 -display none -monitor none \
    -serial "file:$vm_dir/console.log" \
    -drive "file=$vm_dir/root.qcow2,if=virtio,format=qcow2,discard=unmap" \
    -drive "file=$vm_dir/seed.iso,if=virtio,format=raw,readonly=on" \
    -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$ssh_port-:22" &
vm_pid=$!

guest=(ssh -p "$ssh_port" -i "$vm_dir/key" -o IdentitiesOnly=yes -o BatchMode=yes \
    -o ConnectTimeout=3 -o ServerAliveInterval=20 -o ServerAliveCountMax=9 \
    -o UserKnownHostsFile="$vm_dir/known_hosts" -o StrictHostKeyChecking=accept-new ci@127.0.0.1)
for (( attempt = 0; attempt < 150; attempt++ )); do
    kill -0 "$vm_pid"
    if "${guest[@]}" true 2>/dev/null; then
        break
    fi
    sleep 2
done
"${guest[@]}" bash -s -- "$engine" <<'GUEST'
set -euo pipefail
status=0
cloud-init status --wait --long || status=$?
test "$status" -eq 0 || test "$status" -eq 2
getenforce
test "$(getenforce)" = Enforcing
sudo dnf install -y jq npm openssh-clients python3
case "$1" in
    docker)
        sudo dnf install -y dnf5-plugins
        sudo dnf config-manager addrepo --from-repofile https://download.docker.com/linux/fedora/docker-ce.repo
        sudo dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin container-selinux
        sudo install -d /etc/docker
        printf '{"selinux-enabled":true}\n' | sudo tee /etc/docker/daemon.json >/dev/null
        sudo systemctl enable --now docker
        sudo usermod -aG docker "$(id -un)"
        ;;
    podman)
        sudo dnf install -y podman container-selinux
        sudo loginctl enable-linger "$(id -un)"
        ;;
esac
GUEST

tar -C "$repo_root" -cf - src examples test | "${guest[@]}" 'mkdir repo && tar -C repo -xf -'
"${guest[@]}" bash -s -- "$engine" "${DEVCONTAINER_CLI_VERSION:-0.91.0}" "$@" <<'GUEST'
set -euo pipefail
engine="$1"
cli_version="$2"
shift 2
[[ "$(id -u)" != 1000 && "$(id -g)" != 1000 ]]
npm install --no-audit --no-fund --prefix "$PWD/ci-tools" "@devcontainers/cli@$cli_version"
export PATH="$PWD/ci-tools/node_modules/.bin:$PATH"
cd repo
for language in "$@"; do
    REQUIRE_SELINUX=1 ./test/tools/test-wrapper-rebuilds.sh "$engine" "$language"

    # These engine stores belong to the disposable VM. Release disk blocks only
    # after both phases have verified the same host language cache.
    if [[ "$engine" == docker ]]; then
        docker builder prune --all --force
    fi
    "$engine" image prune --all --force
    sync
    sudo fstrim --verbose --quiet-unsupported /
done
GUEST
