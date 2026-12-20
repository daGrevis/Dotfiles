#!/usr/bin/env bash

# Needs DIRIGERA_HOST and DIRIGERA_TOKEN.

# Switch plugs and lights by their names. The action is the last argument.
# With more than one device, toggle turns all off if one is on, else all on.
iot() {
  local action
  for action; do :; done
  local api="https://${DIRIGERA_HOST:?}:8443/v1/devices"
  local auth="Authorization: Bearer ${DIRIGERA_TOKEN:?}"
  local json name matches id is_on hub_name entry pid any_on=false found=() started=() failed=0
  case $action in
    on | off | toggle) [ $# -ge 2 ] ;;
    *) false ;;
  esac || { echo 'usage: iot <name>... on|off|toggle' >&2; return 1; }
  json=$(curl -sfk "$api" -H "$auth") ||
    { echo 'iot: cannot read the devices from the hub' >&2; return 1; }
  while [ $# -gt 1 ]; do
    name=$1
    shift
    matches=$(jq -r --arg name "$name" '
      .[]
      | select((.attributes.customName | ascii_downcase) == ($name | ascii_downcase))
      | select(any(.capabilities.canReceive[]?; . == "isOn"))
      | "\(.id) \(.attributes.isOn) \(.attributes.customName)"
    ' <<<"$json")
    case $matches in
      '') echo "iot: no plug or light with the name \"$name\"" >&2; return 1 ;;
      *$'\n'*) echo "iot: more than one device with the name \"$name\"" >&2; return 1 ;;
    esac
    read -r id is_on hub_name <<<"$matches"
    if [ "$is_on" = true ]; then any_on=true; fi
    found+=("$id $hub_name")
  done
  case $action in
    on) is_on=true ;;
    off) is_on=false ;;
    toggle) if [ $any_on = true ]; then is_on=false; else is_on=true; fi ;;
  esac
  # Send all changes at once, then wait in order, so that the output keeps the
  # order of the names. The subshell has no job control, so zsh prints no job
  # messages.
  (
    for entry in "${found[@]}"; do
      read -r id hub_name <<<"$entry"
      curl -sfk -X PATCH "$api/$id" -H "$auth" -H 'Content-Type: application/json' \
        -d "[{\"attributes\":{\"isOn\":$is_on}}]" &
      started+=("$! $hub_name")
    done
    for entry in "${started[@]}"; do
      read -r pid hub_name <<<"$entry"
      if wait "$pid"; then
        if [ "$is_on" = true ]; then echo "$hub_name: on"; else echo "$hub_name: off"; fi
      else
        echo "iot: the hub did not accept the change for \"$hub_name\"" >&2
        failed=1
      fi
    done
    exit $failed
  )
}

# List the devices with state, reachability, power and battery. The hub gives
# some devices more than one record (a plug and its energy sensor, the buttons
# of a switch). Records with the same relationId make one row.
iot-ls() {
  local json
  json=$(curl -sfk "https://${DIRIGERA_HOST:?}:8443/v1/devices" \
    -H "Authorization: Bearer ${DIRIGERA_TOKEN:?}") ||
    { echo 'iot-ls: cannot read the devices from the hub' >&2; return 1; }
  jq -r '
    map(select(.deviceType != "gateway"))
    | group_by(.relationId // .id)
    | map(
        (map(select(.room)) + .)[0] as $main
        | (map(select(any(.capabilities.canReceive[]?; . == "isOn")))[0].attributes.isOn) as $on
        | (map(.attributes.currentActivePower | numbers)[0]) as $watts
        | (map(.attributes.batteryPercentage | numbers)[0]) as $battery
        | [
            ($main.room.name // "-"),
            $main.attributes.customName,
            $main.deviceType,
            (if $on == null then "-" elif $on then "on" else "off" end),
            (if all(.isReachable) then "yes" else "no" end),
            (if $watts == null then "-" else "\($watts * 10 | round / 10) W" end),
            (if $battery == null then "-" else "\($battery)%" end)
          ]
      )
    | sort_by(.[0], .[1])
    | (["ROOM", "NAME", "TYPE", "STATE", "REACHABLE", "POWER", "BATTERY"], .[])
    | @tsv
  ' <<<"$json" | column -t -s $'\t'
}
