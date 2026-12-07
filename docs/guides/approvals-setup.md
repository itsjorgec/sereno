---
section: Guides
order: 2
---

# Approval setup guides

The text of the five "Show me how" guides in Settings › Approval channels (D-147, ADR 0040 §6). This file is the
source of the words: the build copies each guide into the guide catalog as data (onboarding PRD question 13, Swift
data), and the UI renders it as numbered steps. A change to a step changes this file and the catalog in the same
change.

How to read this file (maintainers):

- `## <title>` starts a guide; the line under it gives its slug, its "as of" date and where it opens from.
- The paragraph after that is the guide's preface, shown above the steps.
- Each numbered item is one step. Bold words are the vendor's exact page and button names (drawn semibold).
- Under a step, each of these is a nested bullet (`   - `), one per line, so the Docs page draws it on its own
  line: `Open:` is an "Open <page>" button with a fixed https address; `Copy:` is a copy button (D-129) with its
  label and value (a value that spans lines follows as a fenced block indented under the `Copy:` bullet);
  `Save as credential:` is the secret paste field with the preset name and kind (onboarding PRD question 11);
  `Required` marks a step that gates the steps after it; `Sereno:` names the field in the channel editor the step
  fills, which the step's "Fill in" button focuses.
- Plain text under a step after one of those bullets is a note, shown below the step's buttons. It is its own
  paragraph, with a blank line before and after it; without the blank lines Markdown runs it into the bullet above.
- `{host}` is the Public URL's host from the pane, `{port}` the listener port (default 8645). While no Public URL
  is set, a value that needs `{host}` shows "Set a public URL first" in place of its copy button.
- Every guide ends with the same line: "Wording on these sites changes. If a button reads slightly differently,
  take the one that means the same."

Open points for the owner's hands-on pass (not shown to users): whether Funnel's `--set-path=/approvals` keeps the
`/approvals` prefix on the request it forwards (ADR 0040 §5 assumes it does; the Funnel guide's last step is the
fallback if it does not), the exact Cloudflare path syntax, and the Teams Developer Portal steps.

## Set up Tailscale Funnel

Slug `tailscale-funnel` · As of 2026-11 · Opens from: the Public URL group's "Show me how", and from every remote
channel's guide when no Public URL is set. This is the recommended way.

Slack and Discord deliver a button click to a web address. Tailscale Funnel gives this Mac a public https address
and passes only the approval requests to Sereno. It is free on Tailscale's Personal plan, needs no domain of your
own, and the connection stays encrypted all the way to this Mac: Tailscale cannot read it. Everything below happens
on Tailscale's site and in Terminal; Sereno never installs or runs Tailscale for you.

1. Install Tailscale on this Mac and sign in. Any account type works; the Personal plan is free.
   - Open: **Download Tailscale** <https://tailscale.com/download/mac>
2. In the Tailscale admin console, open **DNS**. Turn on **MagicDNS** if it is off, then under **HTTPS
   Certificates** click **Enable HTTPS**. Funnel needs both.
   - Open: **DNS settings** <https://login.tailscale.com/admin/dns>
3. Open **Terminal** on this Mac and run this command. It publishes only the `/approvals` path of this Mac's
   Tailscale address and sends it to Sereno. `--bg` keeps it running after you close Terminal and after a restart.
   - Copy: **Funnel command** = `tailscale funnel --bg --https=443 --set-path=/approvals http://127.0.0.1:{port}`

   If Terminal says the command is not found, open the Tailscale menu in the menu bar, choose **Settings**, and
   install the command line tool from there. If Tailscale says Funnel is not enabled for your network, it prints a
   link: open it, click **Enable**, and run the command again.

   - Required
4. Run this command to see the address Funnel gave this Mac. It ends in `.ts.net`.
   - Copy: **Status command** = `tailscale funnel status`
5. Copy the address up to `.ts.net` (leave out `/approvals`) and paste it into **Public URL** in Sereno.
   - Sereno: Public URL
   - Required
6. In Sereno, click **Check reachability**. Sereno sends one request to your address and waits for it to come
   back through the tunnel. "Reachable through …" means it works.
   If it says the request never arrived at Sereno, run step 3 again with
   `http://127.0.0.1:{port}/approvals` as the last part of the command, then check again.

To stop: `tailscale funnel --https=443 --set-path=/approvals off`. Approvals in Slack or Discord then wait until
they time out.

## Set up Cloudflare Tunnel

Slug `cloudflare-tunnel` · As of 2026-11 · Opens from: the Funnel guide's "Use Cloudflare Tunnel instead" link and
the Public URL group's "Show me how" menu.

Use this if you already have a domain on Cloudflare, or cannot install Tailscale. The tunnel is free on every
Cloudflare plan, but it needs a domain you own whose DNS Cloudflare runs. One difference to know: Cloudflare opens
the encrypted connection at its own servers, so Cloudflare can read the approval requests that pass through it.
Each request is signed by Slack or Discord and each answer works only once, so it cannot be changed or reused, but
if that matters to you, use Tailscale Funnel instead. Everything below happens on Cloudflare's site and in
Terminal; Sereno never installs or runs the tunnel for you.

1. Sign in to Cloudflare and make sure your domain is listed under **Websites** (or **Domains**) with an
   **Active** status.
   - Open: **Cloudflare dashboard** <https://dash.cloudflare.com/>
2. Open **Zero Trust**, then **Networks** › **Tunnels**, and click **Create a tunnel**. Choose **Cloudflared**,
   name it `sereno`, and click **Save tunnel**.
   - Open: **Zero Trust** <https://one.dash.cloudflare.com/>
3. Under **Choose your environment** pick **macOS**. Cloudflare shows the commands that install the connector on
   this Mac; copy them from Cloudflare's page into Terminal and run them. They contain your tunnel's key: do not
   share them. When Cloudflare shows the connector as **Connected**, click **Next**.
   - Required
4. Add a public hostname (Cloudflare may call it a **published application route**). **Subdomain**: a name you
   choose, for example `sereno`. **Domain**: your domain. **Path**: the value below. **Service**: **HTTP** and the
   address below. Click **Save**. Add no other route for this hostname.
   - Copy: **Path** = `/approvals/*`
   - Copy: **Service address** = `localhost:{port}`
   - Required
5. Paste `https://` followed by the hostname from step 4 (for example `https://sereno.example.com`) into
   **Public URL** in Sereno.
   - Sereno: Public URL
   - Required
6. In Sereno, click **Check reachability**. "Reachable through …" means it works.

Do not use a "quick tunnel" (an address ending in `trycloudflare.com`): its address changes every time it starts,
and Slack or Discord would keep sending clicks to the old one.

## Set up Slack approvals

Slug `slack-approvals` · As of 2026-11 · Opens from: a Slack channel's editor ("Show me how") and the pane header's
"Show me how" menu.

You create a small Slack app of your own, in your workspace, that posts the question with Approve and Deny buttons
and tells Sereno which one was clicked. Everything below happens on Slack's site, in your browser. Sereno sends
nothing to Slack until a Flow asks a question. You need a Public URL first (Tailscale Funnel or Cloudflare Tunnel).

1. Open **Your Apps** on Slack's site and click **Create New App**, then **From a manifest**. Pick your workspace
   and click **Next**.
   - Open: **Your Apps** <https://api.slack.com/apps>
2. Choose the **JSON** tab, replace what is there with the manifest below, click **Next**, then **Create**. It
   names the app "Sereno", lets it post messages and nothing else, and sets where Slack sends button clicks.
   - Copy: **App manifest** =
     ```json
     {
       "display_information": { "name": "Sereno" },
       "features": { "bot_user": { "display_name": "Sereno", "always_online": false } },
       "oauth_config": { "scopes": { "bot": ["chat:write"] } },
       "settings": {
         "interactivity": { "is_enabled": true, "request_url": "https://{host}/approvals/slack" },
         "org_deploy_enabled": false,
         "socket_mode_enabled": false,
         "token_rotation_enabled": false
       }
     }
     ```
3. Check the address: open **Interactivity & Shortcuts**. **Interactivity** is on and the **Request URL** is the
   one below. If you change your Public URL later, paste the new one here and click **Save Changes**.
   - Copy: **Interactivity Request URL** = `https://{host}/approvals/slack`
4. Open **Install App** (or **OAuth & Permissions**) and click **Install to** your workspace, then **Allow**.
   Copy the **Bot User OAuth Token**; it starts with `xoxb-`. Paste it below.
   - Save as credential: `slack_approvals` (Bearer)
   - Required
5. Open **Basic Information**. Under **App Credentials**, click **Show** beside **Signing Secret**, copy it and
   paste it below. Sereno uses it to check that each click really comes from Slack.
   - Save as credential: `slack_approvals_signing` (Custom)
   - Required
6. In Slack, open the channel where questions should appear and type `/invite @Sereno`. Then click the channel's
   name at the top; the **Channel ID** is at the bottom of the **About** tab. Paste it into Sereno.
   - Sereno: Channel ID
   - Required
7. Choose who may answer. For each person, open their profile in Slack, click **⋯** and choose **Copy member ID**
   (it starts with `U`). Paste each one into **Who can answer** in Sereno.
   - Sereno: Who can answer
8. In Sereno, turn the channel on and click **Check reachability**. Then add an Approval to a Flow, choose this
   channel, and run it: the question appears in the channel.

## Set up Discord approvals

Slug `discord-approvals` · As of 2026-11 · Opens from: a Discord channel's editor ("Show me how") and the pane
header's "Show me how" menu.

You create a Discord application of your own with a bot that posts the question with Approve and Deny buttons,
and Discord tells Sereno which one was clicked. Everything below happens on Discord's site and in the Discord app.
Sereno sends nothing to Discord until a Flow asks a question. You need a Public URL first, and Sereno must be
running when you do the last step, because Discord checks the address right away.

1. Open the **Developer Portal**, click **New Application**, name it "Sereno", accept the terms and click
   **Create**.
   - Open: **Developer Portal** <https://discord.com/developers/applications>
2. On **General Information**, copy the **Public Key** and paste it into **Public key** in Sereno. It is public,
   so Sereno keeps it with the channel, not in Credentials.
   - Sereno: Public key
   - Required
3. Open **Bot** and click **Reset Token**, then **Yes, do it!**, and copy the token. Paste it below. Leave the
   **Privileged Gateway Intents** off; Sereno needs none of them.
   - Save as credential: `discord_approvals` (Custom)
   - Required
4. Open **OAuth2** › **URL Generator**. Under **Scopes** tick **bot**; under **Bot Permissions** tick **View
   Channels** and **Send Messages**. Copy the generated URL at the bottom, open it in your browser, choose your
   server and click **Authorize**.
5. In the Discord app, open **User Settings** › **Advanced** and turn on **Developer Mode**. Right-click the
   channel where questions should appear and choose **Copy Channel ID**. Paste it into Sereno.
   - Sereno: Channel ID
   - Required
6. Choose who may answer: right-click each person and choose **Copy User ID**. Paste each one into **Who can
   answer** in Sereno.
   - Sereno: Who can answer
7. In Sereno, turn the channel on and click **Check reachability**. It must say "Reachable through …" before the
   next step.
8. Back on **General Information**, paste the address below into **Interactions Endpoint URL** and click **Save
   Changes**. Discord sends a check to Sereno; if Discord says the address could not be verified, make sure
   Sereno is open, the channel is on and the Public key matches, then save again.
   - Copy: **Interactions Endpoint URL** = `https://{host}/approvals/discord`
   - Required

## Set up Teams approvals

Slug `teams-approvals` · As of 2026-11 · Opens from: a Teams channel's editor.

Teams sends a button click to an address only through an Azure Bot, which you create in your own Microsoft Azure
account. The bot's free tier is enough; Azure still asks for a subscription. Everything below happens in the
Azure portal, the Teams Developer Portal and Teams. Sereno sends nothing to Microsoft until a Flow asks a question.
You need a Public URL first, and for Teams it must come from Tailscale Funnel, not Cloudflare Tunnel: Teams does
not sign the request itself, so the encrypted connection has to end on this Mac. The Tenant ID in step 2 is required.

1. In the Azure portal, click **Create a resource**, search for **Azure Bot** and click **Create**. **Bot
   handle**: `sereno-approvals`. **Pricing tier**: **Free (F0)**. **Type of App**: **Single Tenant**. **Creation
   type**: **Create new Microsoft App ID**. Click **Review + create**, then **Create**.
   - Open: **Azure portal** <https://portal.azure.com/>
2. Open the new bot, then **Configuration**. Paste the address below into **Messaging endpoint** and click
   **Apply**. Copy the **Microsoft App ID** and the **App Tenant ID** into Sereno.
   - Copy: **Messaging endpoint** = `https://{host}/approvals/teams`
   - Sereno: App ID, Tenant ID
   - Required
3. Still on **Configuration**, click **Manage Password**, then **New client secret**, and click **Add**. Copy the
   secret's **Value** (not its ID) and paste it below. It is shown only once.
   - Save as credential: `teams_approvals` (Custom)
   - Required
4. Open **Channels**, choose **Microsoft Teams**, accept the terms and click **Apply**.
5. Open the Teams **Developer Portal**, click **Apps** › **New app**, name it "Sereno", and under **App
   features** add a **Bot** that uses your existing bot's App ID, for the **Team** scope. Then choose **Publish**
   › **Download the app package**.
   - Open: **Teams Developer Portal** <https://dev.teams.microsoft.com/apps>
6. In Teams, open **Apps** › **Manage your apps** › **Upload an app** and choose the package. Add it to the team
   where questions should appear. Sereno's channel status changes from "Install the bot in a team to finish" to
   "Ready" once Teams says hello. If uploading is not allowed, your Teams admin has to allow custom apps.
   - Required
7. Choose who may answer: in the Microsoft Entra admin center open **Users**, choose each person and copy their
   **Object ID** into **Who can answer** in Sereno.
   - Open: **Entra admin center** <https://entra.microsoft.com/>
   - Sereno: Who can answer
8. In Sereno, turn the channel on and click **Check reachability**.
