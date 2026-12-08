# devimg

A general-purpose development container image for C and Python.

## Overview

- ubuntu 24.04 base with man pages restored
- `dev` user (1000:1000), passwordless sudo
- gcc-13 (default) and gcc-14, LLVM 23
- system python 3.12, uv
- coding agents: claude code and opencode

## Usage

```json
{
  "name": "devimg",
  "image": "ghcr.io/stan1t0/devimg:latest"
}
```

An image can also be tagged by data (`YYYY.MM.DD`) or commit (`sha-<commit>`).

### Agent data persistence

This keeps login and settings across container rebuilds:

```json
"mounts": [
  "source=devimg-claude-${devcontainerId},target=/home/dev/.claude,type=volume"
]
```

`CLAUDE_CONFIG_DIR` already points at `/home/dev/.claude`. Drop
`-${devcontainerId}` to share one login across all projects. Analogous for
opencode:

```json
"mounts": [
  "source=devimg-opencode-${devcontainerId},target=/home/dev/.local/share/opencode,type=volume"
]
```

### Egress firewall

This restricts outbound traffic to an allowlist.

```json
"runArgs": ["--cap-add=NET_ADMIN", "--cap-add=NET_RAW"],
"postStartCommand": "sudo /usr/local/bin/init-firewall.sh",
"waitFor": "postStartCommand"
```

- The base allowlist is `/etc/devimg/firewall-allow.d/base.conf`: GitHub,
  Anthropic/Claude, opencode (`models.dev`, `opencode.ai`), OpenRouter, PyPI,
  Ubuntu/LLVM apt, and the VS Code marketplace. Other model providers go in the
  project allowlist.
- To allow more hosts in a project, add `.devcontainer/firewall-allow.conf`. Put
  one domain, IPv4 address or CIDR on each line; `#` starts a comment, and
  `@github` stands for GitHub's IP ranges.
- `@github` uses GitHub's live `/meta` ranges. That API is rate-limited per IP
  without auth; if the fetch fails, the script warns and uses a copy baked in
  at image build time (`/etc/devimg/github-meta.json`).
- Domains are resolved when the container starts. If a service rotates its IPs,
  restart the container.
- IPv6 egress is dropped.
- The script checks its own result: it fails if `example.com` is reachable or if
  `api.anthropic.com` isn't.
- The firewall limits the network, not the user. `dev` has full sudo and can
  flush the rules.

### Shell history persistence

```json
"mounts": [
  "source=devimg-history-${devcontainerId},target=/commandhistory,type=volume"
]
```

### Timezone

```json
"containerEnv": { "TZ": "${localEnv:TZ:America/New_York}" }
```

### Rootless podman

Add/merge this so files in the bind-mounted workspace are owned by `dev` (your
host UID) instead of a subordinate UID:

```json
"runArgs": ["--userns=keep-id"]
```

## VS Code

The image contains no VS Code extensions or settings. Keep those in each
project's `.vscode/`.

Note that `.vscode/extensions.json` only recommends extensions. Inside a
container they are not installed automatically: you have to click "Install
Workspace Recommended Extensions" each time. To install a set of extensions in
every devcontainer, list them in the VS Code user setting
`dev.containers.defaultExtensions`:

```json
"dev.containers.defaultExtensions": [
  "llvm-vs-code-extensions.vscode-clangd",
  "ms-python.python",
  "anthropic.claude-code"
]
```

For shell setup (prompt, aliases), set `dotfiles.repository` in your VS Code
user settings. It is cloned and installed into every devcontainer.

## gef

gef is installed at `/opt/gef/gef.py` and loaded for every user by
`/etc/gdb/gdbinit.d/gef.py`, so there's nothing to put in `~/.gdbinit`.

To get plain gdb, set `GEF_DISABLE=1`:

```sh
GEF_DISABLE=1 gdb ./prog
```

You'll want this when a debugger front-end drives gdb over the MI interface,
e.g. VS Code's cpptools or webfreak debug adapters. gef's context output can
confuse them, so set it in the launch config's `environment`/`env`. It also
helps for scripted `gdb -batch` runs. gef-extras is not installed.

## Building and testing locally

```sh
make build                  # docker build -t ghcr.io/stan1t0/devimg:local .
make test                   # smoke tests inside the image
make test-firewall          # firewall test (needs NET_ADMIN/NET_RAW)
make shell                  # interactive shell with this repo mounted
make ENGINE=podman build    # use podman instead of docker
```
