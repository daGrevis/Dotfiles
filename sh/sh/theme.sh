#!/usr/bin/env bash

# Source this to get $THEME and the $THEME_* colours of the theme that THEME in
# ~/.env names. home.nix builds the themes from sh/sh/themes.

THEME=$(unset THEME; . "$HOME/.env" > /dev/null 2>&1; echo "$THEME")
if [ ! -f "$HOME/.config/themes/$THEME/theme.sh" ]; then
    [ -n "$THEME" ] && echo "No theme $THEME, using nightfox." >&2
    THEME=nightfox
fi
. "$HOME/.config/themes/$THEME/theme.sh"
