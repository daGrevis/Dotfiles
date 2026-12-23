#!/bin/sh

# A queue of desktop notifications, for programs that cannot show one
# themselves, for example an agent in a container of sbox.
#
#     notify-queue.sh add <title> <message> [url]    queues a notification
#     notify-queue.sh send                           shows each queued
#                                                    notification and removes it
#
# The queue is the directory $NOTIFY_QUEUE, else ~/.local/state/notify-queue.
# Each notification is one JSON file in it. add writes the file under another
# name and then renames it, so that send never reads half a file. add fails
# when the directory does not exist, because a container has another HOME, and
# its notifications would go to a directory that nobody reads.
#
# A container gets this script and the queue as mounts, and calls add with
# NOTIFY_QUEUE set to the path of the queue. For sbox:
#
#     --mount ~/Dotfiles/sh/sh/notify-queue.sh:ro --mount ~/.local/state/notify-queue:rw
#
# Not ~/sh/notify-queue.sh, because it links into /nix/store, and Docker
# Desktop does not share /nix/store.
#
# On macOS, a launchd agent runs send while the queue is not empty, see
# notify-queue in home.nix. send shows each notification with notify.sh, and a
# click opens the URL in the default browser. send keeps only an https URL,
# because a web page can inject instructions into the program that queues, and
# open also starts apps and opens files.

queue=${NOTIFY_QUEUE:-$HOME/.local/state/notify-queue}

usage() {
    sed -n '6,8s/^# \{0,1\}//p' "$0" >&2
    exit 1
}

case $1 in
    add)
        [ -n "$2" ] || usage
        if [ ! -d "$queue" ]; then
            echo "no queue directory $queue: set NOTIFY_QUEUE to its path" >&2
            exit 1
        fi
        tmp=$(mktemp "$queue/.add.XXXXXX") || exit 1
        # The name starts with the time, so that send shows the oldest first.
        jq -n --arg title "$2" --arg message "$3" --arg url "$4" \
            '{ title: $title, message: $message, url: $url }' > "$tmp" &&
            mv "$tmp" "$queue/$(date +%s)-${tmp##*.}.json"
        ;;
    send)
        for file in "$queue"/*.json; do
            [ -f "$file" ] || continue
            title=$(jq -r '.title // empty' "$file" 2> /dev/null)
            message=$(jq -r '.message // empty' "$file" 2> /dev/null)
            url=$(jq -r '.url // empty' "$file" 2> /dev/null)
            case $url in https://*) ;; *) url= ;; esac
            [ -n "$title" ] && "$(dirname "$0")/notify.sh" "$title" "$message" "" "$url"
            rm -f "$file"
        done
        # The file of an add that stopped before the rename. launchd starts
        # send again while the queue is not empty.
        find "$queue" -name '.add.*' -mmin +1 -delete
        ;;
    *) usage ;;
esac
