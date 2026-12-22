#!/bin/bash
HOST="$TRUENAS_HOST"
PORT="$TRUENAS_PORT"
API_ENDPOINT="http://${HOST}:${PORT}/api/v2.0"
API_KEY="$TRUENAS_API_KEY"
WEBHOOK="$DISCORD_WEBHOOK"


discordNotify() {
    local webhook_url="$WEBHOOK"
    local message="$1"
    local type="$2"

    case "$type" in
        "success") 
            color=3124325 ;; # Green
        "failure") 
            color=8728869 ;; # Red
        "info")    
            color=32896 ;; # Teal
        *)
            color=8421504 ;; # Gray
    esac


    local payload='{
        "username": "TrueNAS",
        "avatar_url": "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/truenas.png",

        "embeds": [
            {
                "title": "TrueNAS App Update Notification",
                "color": '"$color"',
                "fields": [
                    {
                        "name": "Type",
                        "value": "'"$type"'",
                        "inline": true
                    },
                    {
                        "name": "Message",
                        "value": "'"$message"'",
                        "inline": true
                    }
                ]
            }
        ]
    }'

    curl -H "Content-Type: application/json" -X POST -d "$payload" "$webhook_url" > /dev/null 2>&1
}
 
getAppsInfo () {
    curl -s -X 'GET' \
    	"${API_ENDPOINT}/app" \
        -H 'accept: application/json' \
        -H "Authorization: Bearer $API_KEY"
}

updateApp () {
    local appName="$1"
    jobId=$(curl -s -X 'POST' \
        "${API_ENDPOINT}/app/upgrade" \
        -H 'accept: application/json' \
        -H "Authorization: Bearer $API_KEY" \
        -H 'Content-Type: application/json' \
        -d '{
            "app_name": "'"$appName"'",
            "options": {}
        }')
    echo "$jobId"
}

getJobInfo () {
    local jobId="$1"
    jobInfo=$(curl -s -X 'GET' \
        "${API_ENDPOINT}/core/get_jobs" \
        -H 'accept: application/json' \
        -H "Authorization: Bearer $API_KEY" | jq --arg jobId "$jobId" '.[] | select(.id == ($jobId | tonumber))')
    echo "$jobInfo"
}

appsInfo=$(getAppsInfo)

mapfile -t apps < <(echo "$appsInfo" | jq -r '.[].name')

updated=0
for app in "${apps[@]}"; do
	currentApp=$(echo "$appsInfo" | jq -r --arg appName "$app" '.[] | select(.name == $appName)')
    currentAppState=$(echo "$currentApp" | jq -r '.state')

    if [ "$currentAppState" != "RUNNING" ]; then
        echo "Skipping app: $app (current state: $currentAppState)"
        continue
    fi

    appUpgrade=$(echo "$currentApp" | jq -r '.upgrade_available')
    if [ "$appUpgrade" == "false" ]; then
        echo "No updates available for app: $app"
        continue
    fi

    currentVersion=$(echo "$currentApp" | jq -r '.version')
    latestVersion=$(echo "$currentApp" | jq -r '.latest_version')

    echo "Updating app: $app ($currentVersion ⇒ $latestVersion)"
    jobId=$(updateApp "$app") && ((updated++))
    echo "Job ID: $jobId"
    discordNotify "Updating app '$app' ($currentVersion ⇒ $latestVersion) with job ID: $jobId." "info"

    attempts=0
    while [ $attempts -lt 50 ]; do
        jobInfo=$(getJobInfo "$jobId")

        appState=$(getAppsInfo | jq -r --arg appName "$app" '.[] | select(.name == $appName) | .state')
        jobState=$(echo "$jobInfo" | jq -r '.state')
        echo "Job State: $jobState, App State: $appState"

        if [ "$jobState" == "SUCCESS" ] && [ "$appState" == "RUNNING" ]; then
            successMsg="App '$app' updated & redeployed successfully."
            echo "$successMsg"
            discordNotify "$successMsg" "success"
            break
        fi

        if [ "$jobState" == "FAILED" ]; then
            echo "Job failed for app: $app"
            echo "$jobInfo" | jq '{id, state, error}'
            discordNotify "Job $jobId failed for '$app' app!" "failure"
            break
        fi

        ((attempts++))
        sleep 2
    done
done

if [ "$updated" -eq 0 ]; then
    printf -- '-%.0s' {1..70} && echo
    noUpdatesMsg="No updates available for any running apps."
    echo "$noUpdatesMsg"
    discordNotify "$noUpdatesMsg" "info"
fi