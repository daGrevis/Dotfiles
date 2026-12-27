#!/usr/bin/env bash

# Gives the theme of ~/.env to the tmux and the kitty that already run. Does
# nothing if they have it, unless --force is set. .zshrc runs it when ~/.env
# changes, and home.nix runs it when a rebuild changes the themes or .tmux.conf.

. "$HOME/sh/theme.sh"

kitty_theme="$HOME/.config/themes/$THEME/kitty.conf"
kitty_link="$HOME/.config/kitty/theme.conf"
if [ "$1" = '--force' ] || [ "$(readlink "$kitty_link")" != "$kitty_theme" ]; then
    ln -sfn "$kitty_theme" "$kitty_link"
    kitty +runpy 'from kitty.utils import reload_conf_in_all_kitties; reload_conf_in_all_kitties()'
fi

if tmux has-session 2> /dev/null; then
    if [ "$1" = '--force' ] || [ "$(tmux show-environment -g THEME 2> /dev/null)" != "THEME=$THEME" ]; then
        # The config reads $THEME_* from the environment of the tmux server,
        # which has the values from when it started, so give it the new ones.
        while IFS== read -r name value; do
            tmux set-environment -g "$name" "$value"
        done < <(env | grep '^THEME')
        tmux source-file "$HOME/.tmux.conf"
    fi
fi
