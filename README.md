# TrueNAS App Updater

Bash scripts that update the running apps on your TrueNAS server and send notifications to Discord.

| Script | TrueNAS version | Connects using |
|---|---|---|
| `update-apps-v1.sh` | Before 27 | REST API |
| `update-apps-v2.sh` | 27 and later | `midclt` |

Apps that aren't running are not updated.

## update-apps-v1.sh (before TrueNAS 27)

Requires `curl` and `jq`. Set these environment variables:

```bash
export TRUENAS_HOST="192.168.1.10"
export TRUENAS_PORT="80"
export TRUENAS_API_KEY="your-api-key"
export DISCORD_WEBHOOK="your-webhook-url"
```

Then run:

```bash
bash update-apps-v1.sh
```

## update-apps-v2.sh (TrueNAS 27 and later)

Run this on the NAS itself as root. No host, port or API key is needed.

```bash
export DISCORD_WEBHOOK="your-webhook-url"
bash update-apps-v2.sh
```

- Updates catalog apps and custom apps that report an available upgrade.
- Shows overall progress across the apps being updated.
- Retries up to 6 times, 1 minute apart, if a registry pull rate limit is hit.

If you schedule either script with cron, make sure the environment variables are set in the cron job.