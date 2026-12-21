# Hetzner Auto Upgrade

**English** · [Türkçe](README.tr.md)

Want a bigger Hetzner Cloud server, but the plan you need is out of stock in your location? This GitHub Actions workflow checks every 5 minutes. As soon as the plan is in stock, it upgrades your server for you and sends you a Telegram message.

You don't need a computer that stays on and you don't need to know how to code. GitHub runs everything, and you set it up in the browser.

## How it works

Every 5 minutes the workflow:

1. Finds your server by name and reads its current plan and location.
2. Asks the Hetzner API whether your target plan is in stock at that location.
3. If it is not, does nothing and checks again on the next run.
4. If it is:
   1. Shuts the server down cleanly. If it is still running after 3 minutes, it forces it off.
   2. Changes the plan.
   3. Turns the server back on.
   4. Checks that the new plan took effect.
5. Sends you a Telegram message and **turns itself off**, so it never runs again by accident.

If anything goes wrong, it tries to turn the server back on, sends you the error and turns itself off.

> Your server is **offline for a few minutes** during the upgrade (usually 1 to 3). The upgrade can start at any hour.

## Setup

### 1. Create your own copy

Click **Use this template → Create a new repository** at the top of this page.

- Make your copy **Public**. GitHub Actions minutes are free and unlimited for public repositories. A private repository running every 5 minutes uses about 8,600 minutes a month, which is far above the 2,000 free minutes. Your tokens are stored as encrypted *secrets*, so nobody can see them, even in a public repository.
- Use the template rather than *Fork*: GitHub turns scheduled workflows off in forks.

### 2. Create a Hetzner API token

1. In the [Hetzner Cloud Console](https://console.hetzner.cloud/), open the **project** that contains your server.
2. Go to **Security → API tokens → Generate API token**.
3. Pick **Read & Write** permission and copy the token. Hetzner shows it only once.

### 3. (Optional, recommended) Set up a Telegram bot

Without Telegram the workflow still works, but the only way to see what happened is the **Actions** tab.

1. Message [@BotFather](https://t.me/BotFather) on Telegram, send `/newbot` and follow the steps. Copy the **bot token** it gives you.
2. Open your new bot and send it any message, for example `hi`.
3. Open `https://api.telegram.org/bot<BOT_TOKEN>/getUpdates` in your browser (put your token in place of `<BOT_TOKEN>`). In the result, find `"chat":{"id":123456789` and copy that number. This is your **chat ID**.

### 4. Add the secrets

In your repository, go to **Settings → Secrets and variables → Actions → Secrets → New repository secret** and add:

| Name | Value |
|---|---|
| `HCLOUD_TOKEN` | Hetzner API token from step 2 |
| `TELEGRAM_BOT_TOKEN` | Bot token from step 3 (optional) |
| `TELEGRAM_CHAT_ID` | Chat ID from step 3 (optional) |

### 5. Add the variables

On the same page, open the **Variables** tab and add each one with **New repository variable**:

| Name | Example | Required | What it means |
|---|---|---|---|
| `SERVER_NAME` | `my-server` | yes | Your server's name exactly as shown in the Hetzner Console |
| `TARGET_TYPE` | `cx33` | yes | The plan you want to move to |
| `UPGRADE_DISK` | `true` | no (default `false`) | `true` also enlarges the disk. You can **never** go back to a smaller plan after that. `false` keeps the disk size, so you can downgrade later. |
| `LOCATION` | `hel1` | no | Safety check: if it is set, the workflow stops when the server is not in this location |
| `NOTIFY_LANG` | `en` | no (default `en`) | Language of the Telegram messages: `en` or `tr` |

Don't add `AUTO_UPGRADE` yet. You will add it in step 7.

### 6. Do a dry run

1. Open the **Actions** tab. If GitHub asks, click **I understand my workflows, go ahead and enable them**.
2. Select **Hetzner server upgrade** on the left, then click **Run workflow**. Leave **Dry run** checked and confirm.

A dry run only checks; it never changes anything. Within a minute you should get a Telegram message like this:

```
🔎 Dry run OK ✅
Server: my-server (cx23, running, hel1)
cx33 is currently NOT AVAILABLE in hel1.
```

If you get an error, the message tells you what to fix: a wrong server name, a token from the wrong project, a typo in the plan name, and so on.

### 7. Turn it on

Add one more variable: `AUTO_UPGRADE` = `true`.

That's it. From now on the workflow checks every 5 minutes and upgrades as soon as it can. To pause it, set `AUTO_UPGRADE` to `false` or delete it.

## After the upgrade

The workflow turns itself off. To use it again, for example for a different server or plan, change the variables. Then go to **Actions → Hetzner server upgrade → ⋯ → Enable workflow**.

## Good to know

- **Same architecture only.** Hetzner can move between Intel/AMD plans (`cx`, `cpx`, `ccx`) or between Arm plans (`cax`), but not from one family to the other. The workflow checks this before it does anything.
- **Same location only.** Hetzner rescales a server in place, so it can't move it to another location.
- **The disk upgrade can't be undone.** With `UPGRADE_DISK=true` the disk grows and the server can never move back to a plan with a smaller disk.
- **Back up first.** Rescaling is a standard Hetzner operation and is generally safe. Still, keep a backup or snapshot of anything important, as you would before any maintenance.
- **Schedules can be late.** When GitHub is busy, a "5 minute" schedule can slip to 10 to 15 minutes.
- **60 days of inactivity.** GitHub turns off scheduled workflows in public repositories with no activity for 60 days. If you're still waiting after two months, make any small commit or re-enable the workflow.
- **Plan names.** See [Hetzner Cloud pricing](https://www.hetzner.com/cloud/) or run `hcloud server-type list`. Use the lowercase name, for example `cx33` or `cpx31`.
- **One server per copy.** To upgrade several servers, create one copy of the template for each.

## Development

`tests/run_tests.sh` runs the script against a mock Hetzner API. It never touches a real server. It needs bash 4.4 or newer and Python 3, and it runs automatically on every push.

## License

[MIT](LICENSE). This is not an official Hetzner project.
