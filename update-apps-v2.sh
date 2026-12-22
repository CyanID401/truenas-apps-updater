#!/bin/bash

WEBHOOK="$DISCORD_WEBHOOK"
MAX_RETRIES=6
RETRY_DELAY=60   # seconds

# ---------------------------------------------------------------------------
# Discord notifications
# ---------------------------------------------------------------------------

discordNotify() {
    local message="$1"
    local type="$2"
    local color

    case "$type" in
        success) color=3124325 ;;  # Green
        failure) color=8728869 ;;  # Red
        info)    color=32896   ;;  # Teal
        *)       color=8421504 ;;  # Gray
    esac

    local payload
    payload=$(
        jq -n \
            --arg m "$message" \
            --arg t "$type" \
            --argjson c "$color" \
            '{
                username: "TrueNAS",
                avatar_url: "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/truenas.png",
                embeds: [
                    {
                        title: "TrueNAS App Update Notification",
                        color: $c,
                        fields: [
                            { name: "Type",    value: $t, inline: true },
                            { name: "Message", value: $m, inline: true }
                        ]
                    }
                ]
            }'
    )

    curl -sf \
        -H "Content-Type: application/json" \
        -d "$payload" \
        "$WEBHOOK" >/dev/null ||
        echo "Discord notification failed" >&2
}

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

progressBar() {
    local finished="$1" total="$2" width=40
    local filled=$((finished * width / total))
    local bar
    bar=$(printf '%*s' "$filled" '' | tr ' ' '#')
    bar+=$(printf '%*s' $((width - filled)) '' | tr ' ' '_')
    echo "Total Progress: [$bar] $finished/$total apps"
}

formatTime() {
    printf '%dm %02ds' $(($1 / 60)) $(($1 % 60))
}

# Wait for the app to leave DEPLOYING, then print one line about it
appSummary() {
    local info state i
    for ((i = 0; i < 60; i++)); do
        info=$(midclt call app.query </dev/null |
            jq -r --arg a "$1" '.[] | select(.name == $a) | "\(.version) \(.state)"')
        state=${info##* }
        [ "$state" != "DEPLOYING" ] && break
        sleep 5
    done
    echo "$1: ${info% *} ($state)"
}

# ---------------------------------------------------------------------------
# Update one app, retrying on pull rate limits
# ---------------------------------------------------------------------------

updateApp() {
    local app="$1"
    local custom="$2"
    local log status attempt pending
    log=$(mktemp)

    for ((attempt = 0; attempt <= MAX_RETRIES; attempt++)); do
        if [ "$custom" = "true" ]; then
            midclt call -j app.pull_images "$app" '{"redeploy": true}' </dev/null >"$log" 2>&1
        else
            # If the version already moved on, redeploy instead of upgrading
            pending=$(
                midclt call app.query </dev/null |
                    jq -r --arg a "$app" '.[] | select(.name == $a) | .upgrade_available'
            )

            if [ "$pending" = "false" ]; then
                midclt call -j app.redeploy "$app" </dev/null >"$log" 2>&1
            else
                midclt call -j app.upgrade "$app" </dev/null >"$log" 2>&1
            fi
        fi
        status=$?

        # Stop on success, on any other error, or when out of retries
        [ "$status" -eq 0 ] && break
        grep -qi "pull rate limit" "$log" || break
        [ "$attempt" -eq "$MAX_RETRIES" ] && break

        echo "Rate limited on $app, retrying in $RETRY_DELAY seconds"
        discordNotify "Rate limited on '$app', retrying in $RETRY_DELAY seconds" "info"
        sleep "$RETRY_DELAY"
    done

    if [ "$status" -eq 0 ]; then
        appSummary "$app"
    else
        cat "$log" >&2
    fi

    rm -f "$log"
    return "$status"
}

# ---------------------------------------------------------------------------
# Query apps
# ---------------------------------------------------------------------------

if ! appsInfo=$(midclt call app.query); then
    discordNotify "Could not query apps" "failure"
    exit 1
fi

mapfile -t queue < <(
    echo "$appsInfo" |
        jq -r '
            .[]
            | select(.state == "RUNNING" and .upgrade_available)
            | [.name, .custom_app, .version, .latest_version]
            | @tsv
        '
)
total=${#queue[@]}

if [ "$total" -eq 0 ]; then
    echo "No updates available for any running apps."
    discordNotify "No updates available for any running apps." "info"
    exit 0
fi

# ---------------------------------------------------------------------------
# Update apps
# ---------------------------------------------------------------------------

finished=0
failed=0
SECONDS=0

echo "Started at $(date '+%H:%M:%S'), $total app(s) to update"
progressBar "$finished" "$total"

for row in "${queue[@]}"; do
    IFS=$'\t' read -r app custom current latest <<<"$row"
    count="$((finished + 1))/$total"
    start=$SECONDS

    echo
    echo "[$count] $(date '+%H:%M:%S') Updating $app ($current ⇒ $latest)"
    discordNotify "[$count] Updating '$app' ($current ⇒ $latest)" "info"

    if updateApp "$app" "$custom"; then
        took=$(formatTime $((SECONDS - start)))
        echo "Done in $took"
        discordNotify "[$count] '$app' updated successfully in $took" "success"
    else
        took=$(formatTime $((SECONDS - start)))
        echo "Update failed for $app after $took"
        discordNotify "[$count] Update failed for '$app' after $took" "failure"
        ((failed++))
    fi

    ((finished++))
    progressBar "$finished" "$total"
done

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

summary="$((total - failed)) updated, $failed failed, total time $(formatTime "$SECONDS")"
echo
echo "$summary"
discordNotify "$summary" "info"