# devimg — design

A prebuilt, general-purpose development container image for C and Python
(systems / security work), published to `ghcr.io/sta1t0/devimg`. The goal is
that a project's devcontainer is a one-liner:

```json
{ "image": "ghcr.io/sta1t0/devimg:latest" }
```

…with no per-project Dockerfile, no `features` (which force a local derived
build), and no `postCreateCommand` downloads.

It supersedes the copy-pasted "Claude Code Sandbox" devcontainer (node:20 base,
npm Claude, always-on firewall) and the `review` devcontainer (Ubuntu + C/Python
toolbox installed partly at `postCreate` time).

## Non-goals

- Web/frontend development (no Node, no Playwright). A `web-*` tag variant can
  be added later if needed.
- Editor configuration. The image carries **no** VS Code extensions or
  settings; those live in each project's `.vscode/` or in the user's VS Code
  settings.
- Personal shell taste (prompt, aliases). That belongs in a dotfiles repo
  (separate follow-up project), applied via VS Code's `dotfiles.repository`.
- Multi-arch images (for now).

## Decisions

### Base and architecture
- `ubuntu:24.04`, **amd64 only**.
- The Dockerfile must stay arch-neutral (`TARGETARCH`, no hardcoded `x86_64`
  URLs) so arm64 is a CI-matrix change later.

### User
- User `dev`, UID/GID 1000. The stock `ubuntu` user (which owns 1000 on 24.04)
  is deleted.
- Passwordless sudo for everything. Accepted consequence: the opt-in firewall
  confines the network, not the user — `dev` can turn it off.
- `updateRemoteUserUID: true` (default) so the devcontainer CLI remaps the UID
  if a host user isn't 1000.

### Devcontainer metadata label
The image embeds a `devcontainer.metadata` label with **only editor-neutral**
properties:
- `remoteUser: dev`, `containerUser: dev`, `updateRemoteUserUID: true`,
  `init: true`.
- Environment (`UV_LINK_MODE`, `CLAUDE_CONFIG_DIR`, …) is set with Dockerfile
  `ENV` rather than metadata `containerEnv`, so it also applies under plain
  `docker run`.
- No `customizations` key, no `capAdd`, no `mounts` (those would make opt-in
  features always-on). `workspaceFolder` is not a supported metadata property;
  projects get the default `/workspaces/<name>`.

### Python
- System `python3` 3.12 (needed anyway: gdb embeds it, gef runs in it), with
  `python3-pip`, `python3-venv`, `python-is-python3`.
- `uv` (pinned ARG) in `/usr/local/bin`, with a uv-managed **Python 3.14**
  preinstalled to `UV_PYTHON_INSTALL_DIR=/opt/uv/python` (outside `$HOME`, so
  home volumes/UID remaps can't hide it).
- Global tools via `uv tool install` into `UV_TOOL_DIR=/opt/uv/tools`, binaries
  in `/usr/local/bin`: `pwntools` (with ROPgadget's executables exposed via
  `--with-executables-from ropgadget`), `ropper`, `ipython`.
  Exception: `ropper` runs on system Python 3.12, because its dependency
  `filebytes` doesn't build on 3.14 (`ast.Str` was removed).
- `UV_LINK_MODE=copy` (cache and bind-mounted `.venv` are on different
  filesystems).

### C toolchain
- gcc 13 (Ubuntu default, remains `cc`/`gcc`) plus `gcc-14`/`g++-14` alongside.
- LLVM from apt.llvm.org, pinned major via `LLVM_VERSION` ARG (currently 23):
  clang, clangd, clang-format, clang-tidy, lld, lldb, libclang-rt (sanitizers),
  exposed unversioned via `update-alternatives`.
- Carried over from `review`: build-essential, gdb, make, cmake, ninja,
  pkg-config, cppcheck, complexity, valgrind, libcunit1-dev, libssl-dev,
  zlib1g-dev, cloc, universal-ctags, doxygen, graphviz, strace, ltrace,
  manpages-dev/posix-dev.
- Added: `bear` (compile_commands.json for Make projects), `ccache`.

### RE / pwn tooling
- **gef** pinned release (`GEF_VERSION` ARG, currently 2026.01) installed to
  `/opt/gef/gef.py`, loaded **system-wide** from `/etc/gdb/gdbinit.d/`.
  `GEF_DISABLE=1` in the environment skips loading it (useful when a debugger
  front-end drives gdb over MI). gef-extras is not installed.
- pwntools, ROPgadget, ropper (Python, via uv tools as above).
- `one_gadget` (Ruby gem, pinned ARG) with `ruby` from apt. It's pinned to
  1.10.0, because 2.x requires Ruby 3.3 or newer and noble ships 3.2.
- `patchelf`, `elfutils`, `binutils`, `hexyl`, `xxd`, `socat`,
  `netcat-openbsd`, `file`.
- Cross-arch prep: `gdb-multiarch`, `qemu-user` (+ `qemu-user-binfmt`).
- Explicitly **not** included: Ghidra, radare2, rizin.

### Networking / misc tools
nmap, tcpdump, iproute2, dnsutils, iptables, ipset, curl, wget, jq, git, gh,
git-delta, ripgrep, fd, fzf, tmux, vim, nano, less, man-db, zip/unzip/xz,
bash-completion, zsh, locales, tzdata.

### Coding agents
Two agents ship side by side in the one image; each project picks which to
run. No variant tags.

#### Claude Code
Three separable pieces:
1. **Binary — always present.** Installed with the native installer
   (`CLAUDE_CODE_VERSION` ARG, default `stable`) as `dev` at build time, into
   `~dev/.local/share/claude` with a symlink in `~dev/.local/bin`.
   Auto-update stays on; updates land in the container's writable layer and
   reset when the container is recreated from a newer image. No Node.
2. **Config persistence — opt-in.** The image sets
   `CLAUDE_CONFIG_DIR=/home/dev/.claude` and creates that directory owned by
   `dev`; the project adds a named volume mount there.
3. **Egress firewall — opt-in.** See below.

Constraint: never mount a volume over all of `/home/dev` — it hides the
`claude` binary.

#### opencode
1. **Binary — always present.** Pinned GitHub release tarball
   (`OPENCODE_VERSION` ARG, exact version), arch mapped from `TARGETARCH`
   (`x64`/`arm64`, non-baseline, glibc), installed root-owned to
   `/usr/local/bin/opencode` — outside `$HOME`. Self-update is disabled with
   `OPENCODE_DISABLE_AUTOUPDATE=1`; upgrade by bumping the ARG. No Node.
2. **Data persistence — opt-in.** opencode uses XDG paths. The image
   pre-creates `~/.local/share/opencode` (auth, sessions, logs),
   `~/.config/opencode`, `~/.local/state/opencode` and `~/.cache/opencode`
   owned by `dev`, so a named volume over any of them is `dev`-owned. Only
   one volume is documented: `~/.local/share/opencode`. Global config
   belongs in the project's `opencode.json` or the user's dotfiles.
3. **Egress firewall** — the base list allows `models.dev`, `opencode.ai` and
   `openrouter.ai`; other providers go in the project allowlist.

### Firewall
- Script `/usr/local/bin/init-firewall.sh`, derived from the Claude Code
  reference script. Enabled per project by adding `NET_ADMIN`/`NET_RAW` caps
  and `postStartCommand: sudo /usr/local/bin/init-firewall.sh`.
- Allowlist sources (two only):
  1. Base list: `/etc/devimg/firewall-allow.d/*.conf` (in image).
  2. Project file: `.devcontainer/firewall-allow.conf` relative to the
     working directory at `postStartCommand` time (the workspace root), or a
     path passed as the first argument.
- Format: one domain, IPv4 address, or IPv4 CIDR per line; `#` comments.
  The special token `@github` expands to GitHub's published meta ranges.
- `/meta` is fetched live, unauthenticated (60 req/h per source IP; shared CI
  runner IPs hit this). On any failure the script logs the HTTP status and
  GitHub's message, then falls back to `/etc/devimg/github-meta.json`, baked in
  the image's last layer (web/api/git ranges plus a `_fetched` timestamp).
  The build fetch uses an optional BuildKit secret `github_token` (CI passes
  `GITHUB_TOKEN`; never stored in a layer) and `GITHUB_META_CACHEBUST`
  (CI: run id) so each CI build refreshes it. No runtime token.
- Policies are reset to ACCEPT before flushing, so a manual re-run works.
- Domains are resolved at start; IPs rotating means a container restart may be
  needed (accepted; no DNS proxy).
- IPv6 egress is dropped when ip6tables is usable (no bypass via v6).
- Self-verifies: `example.com` must be blocked and `api.anthropic.com` reachable,
  else the script fails.
- Base list contains nothing private: GitHub, Anthropic/Claude endpoints,
  opencode (`models.dev`, `opencode.ai`), OpenRouter, PyPI, Ubuntu/LLVM apt archives, VS Code marketplace/update hosts.

### Shell
- Default shell **bash**; zsh installed.
- Neutral, system-wide config only in `/etc/profile.d/` (and `/etc/bash.bashrc`
  / `/etc/zsh/zshrc` hooks): colored man pages, `MANPAGER`, fzf key bindings,
  history that writes to `/commandhistory` when that directory is writable.
- `/commandhistory` exists, owned by `dev`; projects opt in with a volume.

### Locale and timezone
- `en_US.UTF-8` generated; `LANG`/`LC_ALL` set.
- `tzdata` installed, no `TZ` baked in → UTC. Projects opt in via
  `"containerEnv": {"TZ": "${localEnv:TZ:UTC}"}` (preferred) or a read-only
  bind of `/etc/localtime` (inconsistent under rootless podman).

### Publishing
- Public repo `github.com/sta1t0/devimg`, public package
  `ghcr.io/sta1t0/devimg`. Nothing sensitive in the repo or image; CI runs
  gitleaks.

### CI
- Triggers: push to `prime`, `workflow_dispatch`. **No scheduled rebuilds**
  (push something, or dispatch, to pick up Ubuntu security updates).
- Pipeline: gitleaks → hadolint (non-blocking) → build → `test/smoke.sh`
  inside the image → firewall test (with caps) → push.
- Tags: `latest`, `YYYY.MM.DD`, `sha-<short>`.
- Retention: a cleanup job prunes untagged versions and keeps the 26 most
  recent versions. Provenance/SBOM attestations are disabled so pruning
  untagged versions can't break tagged images.
- License: MIT.

### Tests (`test/smoke.sh`, also `make test`)
- Toolchain: compile a fixture with gcc-13, gcc-14, clang; run with
  ASan/UBSan; valgrind clean run; `bear -- make` produces
  `compile_commands.json`; `clangd --check` on it.
- Python: system 3.12, `uv python find 3.14`, `uv init` + `uv sync`,
  `UV_LINK_MODE=copy`.
- Pwn/RE: `pwn version`, `ROPgadget --version`, `ropper --version`,
  `one_gadget --version`, gef loads, `GEF_DISABLE=1` suppresses it,
  `qemu-aarch64 --version`, `gdb-multiarch`.
- Claude: `claude --version` as `dev`, binary owned by `dev`.
- opencode: `opencode --version`, binary root-owned in `/usr/local/bin`,
  `OPENCODE_DISABLE_AUTOUPDATE=1`, XDG dirs owned by `dev`. No network or LLM
  calls (CI has no keys).
- Hygiene: `dev` is 1000:1000 with passwordless sudo, no `ubuntu` user,
  metadata label is valid JSON without `customizations`.
- Baked GitHub meta exists and is valid.
- Firewall (separate run with caps): `example.com` blocked,
  `api.anthropic.com`, `pypi.org`, `models.dev`, `opencode.ai` and
  `openrouter.ai` reachable; a second run with the live `/meta` fetch forced
  to fail uses the baked copy and still reaches GitHub.

### Repo layout
```
Dockerfile
rootfs/                 # COPY'd verbatim into /
  etc/profile.d/devimg.sh
  etc/gdb/gdbinit.d/gef.gdb
  etc/devimg/firewall-allow.d/base.conf
  usr/local/bin/init-firewall.sh
test/smoke.sh
test/firewall.sh
test/fixtures/
examples/devcontainer.json          # minimal
examples/devcontainer.full.json     # all opt-ins enabled
.github/workflows/build.yml
Makefile                # build / test / shell; ENGINE=docker|podman
README.md
LICENSE
```

## Size
About 4.8 GB uncompressed (the apt base layer is about 1.6 GB; then LLVM,
unminimize, gcc-14, qemu-user, and the ~270 MB opencode binary).

## README must cover
- Minimal usage and the opt-in snippets: Claude config volume, opencode data
  volume, firewall
  (+ project allowlist file), shell history volume, timezone (both options).
- Rootless podman: `--userns=keep-id` in `runArgs`.
- Never mount over all of `/home/dev`.
- `.vscode/extensions.json` only *recommends* extensions; use the user setting
  `dev.containers.defaultExtensions` to auto-install everywhere.
- gef: system-wide load, `GEF_DISABLE=1`, why/when.
- No secrets in the repo or image.
- No scheduled rebuilds; how to trigger one.

## Follow-ups (out of scope)
- Dotfiles repo for personal shell config.
- arm64 build.
- Optional `web` variant (Node + Playwright).
