export GPG_TTY=`tty`

setopt AUTO_MENU
setopt ALWAYS_TO_END
setopt COMPLETE_IN_WORD
setopt LIST_PACKED
setopt AUTO_PARAM_KEYS
setopt AUTO_PARAM_SLASH
setopt AUTO_REMOVE_SLASH
setopt INTERACTIVE_COMMENTS

HISTFILE=$HOME/.zsh_history
setopt SHARE_HISTORY
setopt HIST_IGNORE_ALL_DUPS
setopt HIST_SAVE_NO_DUPS
setopt HIST_REDUCE_BLANKS
setopt HIST_IGNORE_SPACE
export HISTSIZE=100000
export SAVEHIST=$HISTSIZE

# Makes the current selection stand out.
zstyle ':completion:*' menu select

# Disables "do you whish to see all possibilities?".
zstyle ':completion:*' list-prompt ''
zstyle ':completion:*' select-prompt ''

# Make capital and small letters the same when auto-completing. If nothing
# starts with the typed text, match it anywhere in the name instead.
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'm:{a-zA-Z}={A-Za-z} l:|=* r:|=*'

# -C skips the slow security re-audit of completion dirs.
autoload -Uz compinit && compinit -C

# Emacs bindings like <C-a> and <C-e>.
bindkey -e

bindkey "^[[H" beginning-of-line; bindkey "^[OH" beginning-of-line
bindkey "^[[F" end-of-line;       bindkey "^[OF" end-of-line
bindkey "^[[3~" delete-char
bindkey "^[[D" backward-char;     bindkey "^[OD" backward-char
bindkey "^[[C" forward-char;      bindkey "^[OC" forward-char

# Don't count "/" or "." characters as part of word when backward deleting.
my-backward-delete-word() {
    local WORDCHARS="*?_-[]~=&;!#$%^(){}<>"
    zle backward-delete-word
}
zle -N my-backward-delete-word
bindkey '^W' my-backward-delete-word

autoload -U up-line-or-beginning-search
autoload -U down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey "^[[A" up-line-or-beginning-search;   bindkey "^[OA" up-line-or-beginning-search
bindkey "^[[B" down-line-or-beginning-search; bindkey "^[OB" down-line-or-beginning-search

# Enable <S-Tab> to select previous menu completion.
bindkey '^[[Z' reverse-menu-complete

# https://stackoverflow.com/a/41420448/458610
function expand-dots() {
    local MATCH
    if [[ $LBUFFER =~ '(^| )\.\.\.+' ]]; then
        LBUFFER=$LBUFFER:fs%\.\.\.%../..%
    fi
}

function expand-dots-then-expand-or-complete() {
    zle expand-dots
    zle expand-or-complete
}

function expand-dots-then-accept-line() {
    zle expand-dots
    zle accept-line
}

zle -N expand-dots
zle -N expand-dots-then-expand-or-complete
zle -N expand-dots-then-accept-line
bindkey '^I' expand-dots-then-expand-or-complete
bindkey '^M' expand-dots-then-accept-line

autoload -z edit-command-line
zle -N edit-command-line
bindkey '^G' edit-command-line

# Alias l might or might not exist so try to remove it.
# If it exists, it would be called instead of the function below.
unalias l 2> /dev/null

# Load env from home-manager home.sessionVariables.
# The file returns early if __HM_SESS_VARS_SOURCED is set. A long-lived tmux
# server keeps that flag in its environment and passes it to every new pane,
# so new vars never load after a switch. Unset it to force a re-source.
unset __HM_SESS_VARS_SOURCED
HM_SESSION_VARS_SH="$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh"
if [ -f $HM_SESSION_VARS_SH ]; then
  source "$HM_SESSION_VARS_SH"
fi

# Load asdf for managing multiple runtime versions of node, ruby and so on.
if [ -z "$ASDF_SH" ]; then
  ASDF_SH="/usr/local/opt/asdf/libexec/asdf.sh"
fi
source "$ASDF_SH"

# Load autojump zsh wrapper.
AUTOJUMP_ZSH="$HOME/.nix-profile/share/autojump/autojump.zsh"
if [ -f $AUTOJUMP_ZSH ]; then
  source "$AUTOJUMP_ZSH"
fi

# Load fzf-tab to show completion matches in fzf. It must load after compinit
# and after the Tab binding, because it calls the widget bound to Tab.
FZF_TAB_ZSH="$HOME/.nix-profile/share/fzf-tab/fzf-tab.plugin.zsh"
if [ -f $FZF_TAB_ZSH ]; then
  source "$FZF_TAB_ZSH"
fi

# Without this, fzf-tab inserts only the common part of the matches and opens
# fzf at the second Tab. With it, fzf-tab opens fzf at the first Tab.
setopt MENU_COMPLETE

# Start the fzf query with the typed text, not the common part of matches.
zstyle ':fzf-tab:*' query-string input

# Ignore case in fzf, the same as the matcher-list does.
zstyle ':fzf-tab:*' fzf-flags --ignore-case

# Use FZF_DEFAULT_OPTS in fzf-tab too. Without this, fzf-tab clears it.
zstyle ':fzf-tab:*' use-fzf-default-opts yes

source ~/sh/prompt.sh

# gcloud
if [ -f '/Users/dagrevis/google-cloud-sdk/path.zsh.inc' ]; then . '/Users/dagrevis/google-cloud-sdk/path.zsh.inc'; fi
if [ -f '/Users/dagrevis/google-cloud-sdk/completion.zsh.inc' ]; then . '/Users/dagrevis/google-cloud-sdk/completion.zsh.inc'; fi

[ -f ~/.fzf.zsh ] && source ~/.fzf.zsh

# Runs before each prompt and each command, and does nothing until ~/.env
# changes. Then it loads the theme again, here and in tmux and kitty.
zmodload -F zsh/stat b:zstat
theme_mtime=none
update_theme() {
  local -a mtime
  zstat -A mtime +mtime ~/.env 2> /dev/null
  [ "$mtime" = "$theme_mtime" ] && return
  theme_mtime="$mtime"

  source ~/sh/theme.sh

  export FZF_DEFAULT_OPTS="--history=$HOME/.fzf_history \
    --bind ctrl-n:next-history,ctrl-p:previous-history,ctrl-r:up,change:top \
    --color='bg+:$THEME_BG3' --color='pointer:$THEME_WHITE' --color='hl:$THEME_GREEN' \
    --no-separator \
    --cycle"

  ~/sh/apply-theme.sh &> /dev/null &!
}
update_theme
precmd_functions+=(update_theme)
preexec_functions+=(update_theme)

command -v fd &> /dev/null
if [ "$?" != "0" ]; then
    export FZF_DEFAULT_COMMAND='find . -type f'
else
    export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude ".git"'
fi

export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"

_fzf_compgen_path() {
  command -v fd &> /dev/null
  if [ "$?" != "0" ]; then
      find "$1" -type f
  else
      fd --hidden --follow --exclude ".git" . "$1"
  fi
}

# Use fd to generate the list for directory completion
_fzf_compgen_dir() {
  command -v fd &> /dev/null
  if [ "$?" != "0" ]; then
      find "$1" -type d
  else
      fd --type d --hidden --follow --exclude ".git" . "$1"
  fi
}

alias blender=/Applications/blender.app/Contents/MacOS/blender

alias c=~/sh/claude.sh

alias claude-usage=~/sh/claude-usage.sh

alias f=~/sh/fetch.sh

alias generate-password=~/sh/generate-password.sh

alias is-over-ssh=~/sh/is-over-ssh.sh

alias toggle-sleep=~/sh/toggle-sleep.sh

alias view-images=~/sh/view-images.sh

if [ -z "$TMUX" ]; then
  # Attach to the most recently used tmux session if not already running inside
  # of tmux, so a reconnect after a dropped SSH connection lands where it was.
  # Start the default session only if no sessions are left.
  session=$(tmux ls -F '#{session_activity} #{session_name}' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
  if [ -n "$session" ]; then
    mux "$session"
  else
    # Starts ~/.config/tmuxinator/default.yml with tmux only, which is faster
    # than mux.js and tmuxinator. Like mux.js, it updates the history.
    { grep -vx default ~/.mux-history 2>/dev/null; echo default; } > ~/.mux-history.tmp && mv ~/.mux-history.tmp ~/.mux-history
    tmux new-session -d -s default -n zsh -c ~ && tmux send-keys -t default f C-m
    tmux -u attach-session -t default
  fi
  unset session
fi
