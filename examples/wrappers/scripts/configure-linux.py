#!/usr/bin/env python3
"""Render a wrapper for a local Linux container engine."""

import argparse
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wrapper", type=Path)
    parser.add_argument("--engine", choices=("docker", "podman"), required=True)
    parser.add_argument("--selinux", action="store_true", help="prepare SELinux bind labels")
    parser.add_argument("--state-dir", type=Path, help="directory holding the wrapper's state")
    args = parser.parse_args()

    config = json.loads(args.wrapper.read_text())
    if args.state_dir:
        state_dir = str(args.state_dir.resolve())
        config["mounts"] = [mount.replace("${localEnv:HOME}", state_dir) for mount in config["mounts"]]
        config["initializeCommand"].extend(["--state-dir", state_dir])

    if args.engine == "podman":
        # These base images assign vscode and node UID/GID 1000. Map the calling
        # user to that identity and preserve the image's passwd and home entries.
        config["updateRemoteUserUID"] = False
        config.setdefault("runArgs", []).append("--userns=keep-id:uid=1000,gid=1000")

    if args.selinux:
        config["workspaceFolder"] = "/workspaces/${localWorkspaceFolderBasename}"
        config["workspaceMount"] = (
            f"source=${{localWorkspaceFolder}},target={config['workspaceFolder']},type=bind"
        )
        if args.engine == "podman":
            config["workspaceMount"] += ",relabel=shared"
            config["mounts"] = [f"{mount},relabel=shared" for mount in config["mounts"]]
        else:
            config["initializeCommand"].extend(["--label-workspace", "${localWorkspaceFolder}"])

    print(json.dumps(config, indent=2))


if __name__ == "__main__":
    main()
