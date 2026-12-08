# syntax=docker/dockerfile:1
# devimg — general-purpose C / Python development image. See DESIGN.md.
FROM ubuntu:24.04

ARG TARGETARCH
ARG LLVM_VERSION=23
ARG UV_VERSION=0.13.13
ARG UV_PYTHON_VERSION=3.14
ARG GEF_VERSION=2026.01
# 2.x requires Ruby >= 3.3; noble ships 3.2
ARG ONE_GADGET_VERSION=1.10.0
ARG CLAUDE_CODE_VERSION=stable
ARG OPENCODE_VERSION=2.4.5

ENV DEBIAN_FRONTEND=noninteractive

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Restore docs and man pages stripped from the minimized Ubuntu image.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends unminimize \
    && { yes || true; } | unminimize \
    && rm -rf /var/lib/apt/lists/*

# Base packages.
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    # c
    build-essential gcc g++ gcc-14 g++-14 libc6-dev gdb gdb-multiarch \
    make cmake ninja-build pkg-config ccache bear \
    cppcheck complexity valgrind libcunit1-dev libssl-dev zlib1g-dev \
    cloc universal-ctags doxygen graphviz \
    # python (system 3.12; gdb embeds it)
    python3 python3-pip python3-venv python3-dev python-is-python3 \
    # re / pwn
    binutils elfutils patchelf hexyl xxd socat netcat-openbsd file \
    strace ltrace ruby qemu-user qemu-user-binfmt \
    # networking
    nmap tcpdump iproute2 iputils-ping bind9-dnsutils \
    iptables ipset aggregate \
    # tools
    ca-certificates curl wget gnupg git gh git-delta jq ripgrep fd-find fzf \
    tmux vim nano less man-db manpages-dev manpages-posix-dev \
    zip unzip tar xz-utils zstd bash-completion zsh sudo locales tzdata \
    procps lsb-release \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# LLVM from apt.llvm.org, exposed unversioned via update-alternatives.
# hadolint ignore=DL3008
RUN install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key \
       | gpg --dearmor -o /etc/apt/keyrings/llvm.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/llvm.gpg] https://apt.llvm.org/noble/ llvm-toolchain-noble-${LLVM_VERSION} main" \
       > /etc/apt/sources.list.d/llvm.list \
    && apt-get update && apt-get install -y --no-install-recommends \
       clang-${LLVM_VERSION} clangd-${LLVM_VERSION} clang-format-${LLVM_VERSION} \
       clang-tidy-${LLVM_VERSION} lld-${LLVM_VERSION} lldb-${LLVM_VERSION} \
       llvm-${LLVM_VERSION} libclang-rt-${LLVM_VERSION}-dev \
    && for t in clang clang++ clangd clang-format clang-tidy lld ld.lld lldb \
                llvm-symbolizer llvm-objdump llvm-cov llvm-profdata; do \
         update-alternatives --install /usr/bin/$t $t /usr/bin/$t-${LLVM_VERSION} 100; \
       done \
    && rm -rf /var/lib/apt/lists/*

# Locale
RUN locale-gen en_US.UTF-8
ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

# uv + a uv-managed Python, and global Python tools, all outside $HOME.
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python \
    UV_TOOL_DIR=/opt/uv/tools \
    UV_TOOL_BIN_DIR=/usr/local/bin \
    UV_LINK_MODE=copy
RUN case "${TARGETARCH:-amd64}" in \
      amd64) uv_target=x86_64-unknown-linux-gnu ;; \
      arm64) uv_target=aarch64-unknown-linux-gnu ;; \
      *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && curl -fsSL "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_target}.tar.gz" \
       | tar -xz -C /usr/local/bin --strip-components=1 "uv-${uv_target}/uv" "uv-${uv_target}/uvx" \
    && uv python install "${UV_PYTHON_VERSION}" \
    && uv tool install --python "${UV_PYTHON_VERSION}" pwntools --with-executables-from ropgadget \
    # ropper dep filebytes does not build on 3.14 (ast.Str removed); use system 3.12
    && uv tool install --python /usr/bin/python3.12 ropper \
    && uv tool install --python "${UV_PYTHON_VERSION}" ipython \
    && uv cache clean

# gef (loaded system-wide by rootfs/etc/gdb/gdbinit.d/gef.py).
RUN install -d /opt/gef \
    && curl -fsSL "https://raw.githubusercontent.com/hugsy/gef/${GEF_VERSION}/gef.py" -o /opt/gef/gef.py

# one_gadget.
RUN gem install one_gadget -v "${ONE_GADGET_VERSION}" --no-document

# opencode: pinned release binary, root-owned, no self-update.
ENV OPENCODE_DISABLE_AUTOUPDATE=1
RUN case "${TARGETARCH:-amd64}" in \
      amd64) oc_arch=x64 ;; \
      arm64) oc_arch=arm64 ;; \
      *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && curl -fsSL "https://github.com/sst/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-${oc_arch}.tar.gz" \
       | tar -xz -C /usr/local/bin opencode \
    && chown root:root /usr/local/bin/opencode \
    && chmod 0755 /usr/local/bin/opencode \
    && opencode --version

# User dev (1000:1000) replacing the stock ubuntu user; passwordless sudo.
RUN userdel -r ubuntu 2>/dev/null || true \
    && groupadd -g 1000 dev \
    && useradd -m -u 1000 -g 1000 -s /bin/bash dev \
    && echo "dev ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/dev \
    && chmod 0440 /etc/sudoers.d/dev \
    && install -d -o dev -g dev /commandhistory /home/dev/.claude \
       /home/dev/.cache /home/dev/.cache/uv /home/dev/.local /home/dev/.local/bin \
       /home/dev/.local/share /home/dev/.local/share/opencode \
       /home/dev/.local/state /home/dev/.local/state/opencode \
       /home/dev/.config /home/dev/.config/opencode /home/dev/.cache/opencode \
    && chown -R dev:dev /opt/uv

COPY rootfs/ /
RUN chmod 0755 /usr/local/bin/init-firewall.sh \
    && echo '[ -r /etc/profile.d/devimg.sh ] && . /etc/profile.d/devimg.sh' >> /etc/bash.bashrc \
    && echo '[ -r /etc/profile.d/devimg.sh ] && . /etc/profile.d/devimg.sh' >> /etc/zsh/zshrc

# Claude Code native install as dev (auto-updates into its own home).
USER dev
WORKDIR /home/dev
ENV PATH=/home/dev/.local/bin:${PATH} \
    CLAUDE_CONFIG_DIR=/home/dev/.claude \
    DEVCONTAINER=true \
    EDITOR=vim \
    VISUAL=vim
RUN curl -fsSL https://claude.ai/install.sh | bash -s "${CLAUDE_CODE_VERSION}" \
    && rm -rf /home/dev/.claude/downloads \
    && claude --version

# Fallback copy of GitHub's meta ranges for init-firewall.sh (IPv4/IPv6
# web/api/git only). Last layer so GITHUB_META_CACHEBUST refreshes only this.
# The optional github_token secret avoids the shared-IP rate limit in CI; it is
# never written to a layer.
ARG GITHUB_META_CACHEBUST=
USER root
RUN --mount=type=secret,id=github_token,required=false \
    auth=(); \
    if [ -s /run/secrets/github_token ]; then \
      auth=(-H "Authorization: Bearer $(cat /run/secrets/github_token)"); \
    fi; \
    echo "github meta cachebust: ${GITHUB_META_CACHEBUST:-none}" \
    && curl -fsS --retry 3 --connect-timeout 10 "${auth[@]}" https://api.github.com/meta \
       | jq -e '{web, api, git, _fetched: (now | todate)} | select((.web | length > 0) and (.api | length > 0) and (.git | length > 0))' \
       > /etc/devimg/github-meta.json \
    && chmod 0644 /etc/devimg/github-meta.json
USER dev

# Editor-neutral devcontainer defaults (no customizations, caps, or mounts).
LABEL devcontainer.metadata='[{"remoteUser":"dev","containerUser":"dev","updateRemoteUserUID":true,"init":true}]' \
      org.opencontainers.image.title="devimg" \
      org.opencontainers.image.description="General-purpose C / Python development container" \
      org.opencontainers.image.source="https://github.com/stan1t0/devimg" \
      org.opencontainers.image.licenses="MIT"

CMD ["/bin/bash", "-l"]
