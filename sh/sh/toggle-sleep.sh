#!/bin/sh

# Toggles the system-wide SleepDisabled setting of pmset. When it is on, the
# Mac does not sleep, also with the lid closed, on battery and without an
# external display, so a long task keeps running. On Apple Silicon, caffeinate
# and "sleep 0" do not stop the sleep of a closed lid. Only this setting does.
#
# pmset needs root to change the setting, so the script runs itself again with
# sudo, which asks for the password. pmset -g shows the "SleepDisabled 1" line
# only when the setting is on, so a missing line means off.

set -eu

if [ "$(id -u)" -ne 0 ]; then
    exec sudo "$0" "$@"
fi

if pmset -g | grep -q 'SleepDisabled[[:space:]]*1'; then
    pmset -a disablesleep 0
    echo "Sleep is on. The Mac sleeps again when you close the lid."
else
    pmset -a disablesleep 1
    echo "Sleep is off. The Mac stays awake when you close the lid."
fi
