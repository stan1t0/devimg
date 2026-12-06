# devimg: neutral, system-wide shell defaults (bash and zsh).
# Personal taste (prompt, aliases) belongs in a dotfiles repo.
[ -n "${__DEVIMG_PROFILE:-}" ] && return 0
__DEVIMG_PROFILE=1

# Colored man pages.
export LESS_TERMCAP_mb="$(printf '\033[1;32m')"
export LESS_TERMCAP_md="$(printf '\033[1;34m')"
export LESS_TERMCAP_me="$(printf '\033[0m')"
export LESS_TERMCAP_so="$(printf '\033[01;44;37m')"
export LESS_TERMCAP_se="$(printf '\033[0m')"
export LESS_TERMCAP_us="$(printf '\033[1;32m')"
export LESS_TERMCAP_ue="$(printf '\033[0m')"
export MANPAGER="less -R"
export MANROFFOPT="-c"

# Interactive-only below.
case $- in *i*) ;; *) return 0 ;; esac

if [ -n "${BASH_VERSION:-}" ]; then
    if [ -d /commandhistory ] && [ -w /commandhistory ]; then
        export HISTFILE=/commandhistory/.bash_history
    fi
    HISTSIZE=50000
    HISTFILESIZE=100000
    shopt -s histappend
    case "${PROMPT_COMMAND:-}" in *"history -a"*) ;; *) PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}" ;; esac
    [ -r /usr/share/doc/fzf/examples/key-bindings.bash ] && . /usr/share/doc/fzf/examples/key-bindings.bash
elif [ -n "${ZSH_VERSION:-}" ]; then
    if [ -d /commandhistory ] && [ -w /commandhistory ]; then
        export HISTFILE=/commandhistory/.zsh_history
    fi
    HISTSIZE=50000
    SAVEHIST=100000
    setopt INC_APPEND_HISTORY
    [ -r /usr/share/doc/fzf/examples/key-bindings.zsh ] && . /usr/share/doc/fzf/examples/key-bindings.zsh
fi
