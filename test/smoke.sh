#!/bin/bash
# devimg smoke tests. Runs inside the image as the default user.
set -uo pipefail

pass=0
fail=0
ok()   { echo "  ok   $*"; pass=$((pass + 1)); }
bad()  { echo "  FAIL $*"; fail=$((fail + 1)); }
check() { local name=$1; shift; if out=$("$@" 2>&1); then ok "$name"; else bad "$name"; echo "$out" | sed 's/^/       /' | tail -20; fi; }
section() { echo "== $*"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -r "$(dirname "$0")/fixtures/." "$work/"
cd "$work" || exit 1

section "identity"
check "user is dev 1000:1000" test "$(id -un):$(id -u):$(id -g)" = "dev:1000:1000"
check "passwordless sudo" sudo -n true
check "no ubuntu user" bash -c '! getent passwd ubuntu'
check "locale en_US.UTF-8" test "$LANG" = "en_US.UTF-8"
check "TZ unset (UTC)" test "$(date +%Z)" = "UTC"
check "man pages present" man -w ls

section "c toolchain"
check "gcc is 13" bash -c 'gcc -dumpversion | grep -q "^13"'
check "gcc-14 present" bash -c 'gcc-14 -dumpversion | grep -q "^14"'
check "clang unversioned → pinned major" bash -c 'clang --version | grep -q "clang version"'
check "clangd present" clangd --version
check "clang-format present" clang-format --version
check "clang-tidy present" clang-tidy --version
for cc in gcc gcc-14 clang; do
    check "$cc build+run" bash -c "$cc -Wall -Wextra -o hello-$cc hello.c && ./hello-$cc | grep -q 'devimg ok'"
done
check "gcc asan+ubsan" bash -c 'gcc -g -fsanitize=address,undefined -o hello-asan hello.c && ./hello-asan'
check "clang asan+ubsan" bash -c 'clang -g -fsanitize=address,undefined -o hello-casan hello.c && ./hello-casan'
check "valgrind clean" valgrind --error-exitcode=1 --leak-check=full -q ./hello-gcc
check "bear compile_commands" bash -c 'make clean >/dev/null && bear -- make >/dev/null && jq -e "length > 0" compile_commands.json'
check "clangd --check" clangd --check=hello.c
for t in cmake ninja ccache cppcheck ctags gdb gdb-multiarch lldb strace ltrace; do
    check "$t present" bash -c "command -v $t"
done

section "python"
check "system python 3.12" bash -c 'python3 --version | grep -q "3\.12"'
check "python → python3" bash -c 'python --version | grep -q "3\.12"'
check "uv present" uv --version
check "uv python 3.14 baked" uv python find --no-python-downloads 3.14
check "UV_LINK_MODE=copy" test "${UV_LINK_MODE:-}" = "copy"
check "uv init+sync (offline python)" bash -c 'uv init -q --no-workspace proj && cd proj && UV_PYTHON_DOWNLOADS=never uv sync -q && .venv/bin/python --version | grep -q "3\.14"'
check "ipython" ipython --version

section "re / pwn"
check "pwntools" pwn version
check "ROPgadget" ROPgadget --version
check "ropper" ropper --version
check "one_gadget" one_gadget --version
check "gef loads" bash -c 'gdb -q -batch -ex "gef help" 2>&1 | grep -q "GEF - GDB Enhanced Features"'
check "GEF_DISABLE=1 suppresses gef" bash -c '! GEF_DISABLE=1 gdb -q -batch -ex "gef help" 2>&1 | grep -q "GEF - GDB Enhanced Features"'
check "qemu-aarch64" qemu-aarch64 --version
for t in patchelf hexyl xxd socat nc eu-readelf checksec; do
    case $t in
        checksec) check "pwn checksec" pwn checksec --help ;;
        *) check "$t present" bash -c "command -v $t" ;;
    esac
done

section "claude"
check "claude --version" claude --version
check "claude binary owned by dev" bash -c 'test "$(stat -c %U "$(readlink -f "$(command -v claude)")")" = dev'
check "CLAUDE_CONFIG_DIR" test "${CLAUDE_CONFIG_DIR:-}" = "/home/dev/.claude"
check "firewall script installed" test -x /usr/local/bin/init-firewall.sh
check "baked GitHub meta valid" jq -e '(.web|length>0) and (.api|length>0) and (.git|length>0) and ._fetched' /etc/devimg/github-meta.json

section "opencode"
check "opencode --version" opencode --version
check "opencode at /usr/local/bin, root-owned" bash -c 'test "$(command -v opencode)" = /usr/local/bin/opencode && test "$(stat -c %U /usr/local/bin/opencode)" = root'
check "OPENCODE_DISABLE_AUTOUPDATE=1" test "${OPENCODE_DISABLE_AUTOUPDATE:-}" = "1"
for d in .local/share/opencode .local/state/opencode .config/opencode .cache/opencode; do
    check "~/$d owned by dev" bash -c "test \"\$(stat -c %U \"\$HOME/$d\")\" = dev"
done

section "shell"
check "/commandhistory writable" test -w /commandhistory
check "bash interactive HISTFILE" bash -ic 'test "$HISTFILE" = /commandhistory/.bash_history'
check "zsh present" zsh -c true

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
