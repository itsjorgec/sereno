// ApprovalGuideCatalog — the five "Show me how" guides of Settings › Approval channels (D-147, ADR 0040 §6) as data.
// The words are `docs/guides/approvals-setup.md`, transcribed one to one; `ApprovalGuideCatalogTests` parses that file
// and fails when the two differ, so a change to a step changes both in the same commit. `{host}` and `{port}` are
// filled from the pane (`GuideValues`).

import FlowStore

enum ApprovalGuides {
    /// Every guide, in the header menu's order (D-146: Tailscale Funnel, Cloudflare Tunnel, Slack, Discord, Teams).
    static let all: [Guide] = [tailscaleFunnel, cloudflareTunnel, slackApprovals, discordApprovals, teamsApprovals]

    /// The guide `slug` names, or `nil`.
    static func guide(slug: String) -> Guide? {
        all.first { $0.slug == slug }
    }

    /// The setup guide for a remote channel kind; `nil` for This Mac.
    static func guide(for kind: ApprovalChannelRecord.Kind) -> Guide? {
        switch kind {
        case .mac: nil
        case .slack: slackApprovals
        case .discord: discordApprovals
        case .teams: teamsApprovals
        }
    }
}

extension ApprovalGuides {
    static let tailscaleFunnel = Guide(
        slug: "tailscale-funnel",
        title: "Set up Tailscale Funnel",
        preface: """
        Slack and Discord deliver a button click to a web address. Tailscale Funnel gives this Mac a public \
        https address and passes only the approval requests to Sereno. It is free on Tailscale's Personal plan, \
        needs no domain of your own, and the connection stays encrypted all the way to this Mac: Tailscale \
        cannot read it. Everything below happens on Tailscale's site and in Terminal; Sereno never installs or \
        runs Tailscale for you.
        """,
        steps: [
            GuideStep(
                text: """
                Install Tailscale on this Mac and sign in. Any account type works; the Personal plan is free.
                """,
                opens: [
                    GuideLink(title: "Download Tailscale", url: "https://tailscale.com/download/mac"),
                ]
            ),
            GuideStep(
                text: """
                In the Tailscale admin console, open **DNS**. Turn on **MagicDNS** if it is off, then under \
                **HTTPS Certificates** click **Enable HTTPS**. Funnel needs both.
                """,
                opens: [
                    GuideLink(title: "DNS settings", url: "https://login.tailscale.com/admin/dns"),
                ]
            ),
            GuideStep(
                text: """
                Open **Terminal** on this Mac and run this command. It publishes only the `/approvals` path of \
                this Mac's Tailscale address and sends it to Sereno. `--bg` keeps it running after you close \
                Terminal and after a restart.
                """,
                notes: [
                    """
                    If Terminal says the command is not found, open the Tailscale menu in the menu bar, choose \
                    **Settings**, and install the command line tool from there. If Tailscale says Funnel is not \
                    enabled for your network, it prints a link: open it, click **Enable**, and run the command \
                    again.
                    """,
                ],
                copies: [
                    GuideCopy(label: "Funnel command", value: """
                    tailscale funnel --bg --https=443 --set-path=/approvals http://127.0.0.1:{port}
                    """),
                ],
                required: true
            ),
            GuideStep(
                text: "Run this command to see the address Funnel gave this Mac. It ends in `.ts.net`.",
                copies: [
                    GuideCopy(label: "Status command", value: "tailscale funnel status"),
                ]
            ),
            GuideStep(
                text: """
                Copy the address up to `.ts.net` (leave out `/approvals`) and paste it into **Public URL** in \
                Sereno.
                """,
                fields: [.publicURL],
                required: true
            ),
            GuideStep(
                text: """
                In Sereno, click **Check reachability**. Sereno sends one request to your address and waits for \
                it to come back through the tunnel. "Reachable through …" means it works. If it says the request \
                never arrived at Sereno, run step 3 again with `http://127.0.0.1:{port}/approvals` as the last \
                part of the command, then check again.
                """
            ),
        ],
        closing: [
            """
            To stop: `tailscale funnel --https=443 --set-path=/approvals off`. Approvals in Slack or Discord \
            then wait until they time out.
            """,
        ]
    )
}

extension ApprovalGuides {
    static let cloudflareTunnel = Guide(
        slug: "cloudflare-tunnel",
        title: "Set up Cloudflare Tunnel",
        preface: """
        Use this if you already have a domain on Cloudflare, or cannot install Tailscale. The tunnel is free on \
        every Cloudflare plan, but it needs a domain you own whose DNS Cloudflare runs. One difference to know: \
        Cloudflare opens the encrypted connection at its own servers, so Cloudflare can read the approval \
        requests that pass through it. Each request is signed by Slack or Discord and each answer works only \
        once, so it cannot be changed or reused, but if that matters to you, use Tailscale Funnel instead. \
        Everything below happens on Cloudflare's site and in Terminal; Sereno never installs or runs the tunnel \
        for you.
        """,
        steps: [
            GuideStep(
                text: """
                Sign in to Cloudflare and make sure your domain is listed under **Websites** (or **Domains**) \
                with an **Active** status.
                """,
                opens: [
                    GuideLink(title: "Cloudflare dashboard", url: "https://dash.cloudflare.com/"),
                ]
            ),
            GuideStep(
                text: """
                Open **Zero Trust**, then **Networks** › **Tunnels**, and click **Create a tunnel**. Choose \
                **Cloudflared**, name it `sereno`, and click **Save tunnel**.
                """,
                opens: [
                    GuideLink(title: "Zero Trust", url: "https://one.dash.cloudflare.com/"),
                ]
            ),
            GuideStep(
                text: """
                Under **Choose your environment** pick **macOS**. Cloudflare shows the commands that install the \
                connector on this Mac; copy them from Cloudflare's page into Terminal and run them. They contain \
                your tunnel's key: do not share them. When Cloudflare shows the connector as **Connected**, \
                click **Next**.
                """,
                required: true
            ),
            GuideStep(
                text: """
                Add a public hostname (Cloudflare may call it a **published application route**). **Subdomain**: \
                a name you choose, for example `sereno`. **Domain**: your domain. **Path**: the value below. \
                **Service**: **HTTP** and the address below. Click **Save**. Add no other route for this \
                hostname.
                """,
                copies: [
                    GuideCopy(label: "Path", value: "/approvals/*"),
                    GuideCopy(label: "Service address", value: "localhost:{port}"),
                ],
                required: true
            ),
            GuideStep(
                text: """
                Paste `https://` followed by the hostname from step 4 (for example `https://sereno.example.com`) \
                into **Public URL** in Sereno.
                """,
                fields: [.publicURL],
                required: true
            ),
            GuideStep(
                text: "In Sereno, click **Check reachability**. \"Reachable through …\" means it works."
            ),
        ],
        closing: [
            """
            Do not use a "quick tunnel" (an address ending in `trycloudflare.com`): its address changes every \
            time it starts, and Slack or Discord would keep sending clicks to the old one.
            """,
        ]
    )
}

extension ApprovalGuides {
    static let slackApprovals = Guide(
        slug: "slack-approvals",
        title: "Set up Slack approvals",
        preface: """
        You create a small Slack app of your own, in your workspace, that posts the question with Approve and \
        Deny buttons and tells Sereno which one was clicked. Everything below happens on Slack's site, in your \
        browser. Sereno sends nothing to Slack until a Flow asks a question. You need a Public URL first \
        (Tailscale Funnel or Cloudflare Tunnel).
        """,
        steps: [
            GuideStep(
                text: """
                Open **Your Apps** on Slack's site and click **Create New App**, then **From a manifest**. Pick \
                your workspace and click **Next**.
                """,
                opens: [
                    GuideLink(title: "Your Apps", url: "https://api.slack.com/apps"),
                ]
            ),
            GuideStep(
                text: """
                Choose the **JSON** tab, replace what is there with the manifest below, click **Next**, then \
                **Create**. It names the app "Sereno", lets it post messages and nothing else, and sets where \
                Slack sends button clicks.
                """,
                copies: [
                    GuideCopy(label: "App manifest", value: """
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
                    """),
                ]
            ),
            GuideStep(
                text: """
                Check the address: open **Interactivity & Shortcuts**. **Interactivity** is on and the **Request \
                URL** is the one below. If you change your Public URL later, paste the new one here and click \
                **Save Changes**.
                """,
                copies: [
                    GuideCopy(label: "Interactivity Request URL", value: "https://{host}/approvals/slack"),
                ]
            ),
            GuideStep(
                text: """
                Open **Install App** (or **OAuth & Permissions**) and click **Install to** your workspace, then \
                **Allow**. Copy the **Bot User OAuth Token**; it starts with `xoxb-`. Paste it below.
                """,
                credential: GuideCredential(name: "slack_approvals", kind: .bearer),
                required: true
            ),
            GuideStep(
                text: """
                Open **Basic Information**. Under **App Credentials**, click **Show** beside **Signing Secret**, \
                copy it and paste it below. Sereno uses it to check that each click really comes from Slack.
                """,
                credential: GuideCredential(name: "slack_approvals_signing", kind: .custom),
                required: true
            ),
            GuideStep(
                text: """
                In Slack, open the channel where questions should appear and type `/invite @Sereno`. Then click \
                the channel's name at the top; the **Channel ID** is at the bottom of the **About** tab. Paste \
                it into Sereno.
                """,
                fields: [.channelID],
                required: true
            ),
            GuideStep(
                text: """
                Choose who may answer. For each person, open their profile in Slack, click **⋯** and choose \
                **Copy member ID** (it starts with `U`). Paste each one into **Who can answer** in Sereno.
                """,
                fields: [.whoCanAnswer]
            ),
            GuideStep(
                text: """
                In Sereno, turn the channel on and click **Check reachability**. Then add an Approval to a Flow, \
                choose this channel, and run it: the question appears in the channel.
                """
            ),
        ],
        closing: []
    )
}

extension ApprovalGuides {
    static let discordApprovals = Guide(
        slug: "discord-approvals",
        title: "Set up Discord approvals",
        preface: """
        You create a Discord application of your own with a bot that posts the question with Approve and Deny \
        buttons, and Discord tells Sereno which one was clicked. Everything below happens on Discord's site and \
        in the Discord app. Sereno sends nothing to Discord until a Flow asks a question. You need a Public URL \
        first, and Sereno must be running when you do the last step, because Discord checks the address right \
        away.
        """,
        steps: [
            GuideStep(
                text: """
                Open the **Developer Portal**, click **New Application**, name it "Sereno", accept the terms and \
                click **Create**.
                """,
                opens: [
                    GuideLink(title: "Developer Portal", url: "https://discord.com/developers/applications"),
                ]
            ),
            GuideStep(
                text: """
                On **General Information**, copy the **Public Key** and paste it into **Public key** in Sereno. \
                It is public, so Sereno keeps it with the channel, not in Credentials.
                """,
                fields: [.publicKey],
                required: true
            ),
            GuideStep(
                text: """
                Open **Bot** and click **Reset Token**, then **Yes, do it!**, and copy the token. Paste it \
                below. Leave the **Privileged Gateway Intents** off; Sereno needs none of them.
                """,
                credential: GuideCredential(name: "discord_approvals", kind: .custom),
                required: true
            ),
            GuideStep(
                text: """
                Open **OAuth2** › **URL Generator**. Under **Scopes** tick **bot**; under **Bot Permissions** \
                tick **View Channels** and **Send Messages**. Copy the generated URL at the bottom, open it in \
                your browser, choose your server and click **Authorize**.
                """
            ),
            GuideStep(
                text: """
                In the Discord app, open **User Settings** › **Advanced** and turn on **Developer Mode**. \
                Right-click the channel where questions should appear and choose **Copy Channel ID**. Paste it \
                into Sereno.
                """,
                fields: [.channelID],
                required: true
            ),
            GuideStep(
                text: """
                Choose who may answer: right-click each person and choose **Copy User ID**. Paste each one into \
                **Who can answer** in Sereno.
                """,
                fields: [.whoCanAnswer]
            ),
            GuideStep(
                text: """
                In Sereno, turn the channel on and click **Check reachability**. It must say "Reachable through \
                …" before the next step.
                """
            ),
            GuideStep(
                text: """
                Back on **General Information**, paste the address below into **Interactions Endpoint URL** and \
                click **Save Changes**. Discord sends a check to Sereno; if Discord says the address could not \
                be verified, make sure Sereno is open, the channel is on and the Public key matches, then save \
                again.
                """,
                copies: [
                    GuideCopy(label: "Interactions Endpoint URL", value: "https://{host}/approvals/discord"),
                ],
                required: true
            ),
        ],
        closing: []
    )
}

extension ApprovalGuides {
    static let teamsApprovals = Guide(
        slug: "teams-approvals",
        title: "Set up Teams approvals",
        preface: """
        Teams sends a button click to an address only through an Azure Bot, which you create in your own \
        Microsoft Azure account. The bot's free tier is enough; Azure still asks for a subscription. Everything \
        below happens in the Azure portal, the Teams Developer Portal and Teams. Sereno sends nothing to \
        Microsoft until a Flow asks a question. You need a Public URL first, and for Teams it must come from \
        Tailscale Funnel, not Cloudflare Tunnel: Teams does not sign the request itself, so the encrypted connection \
        has to end on this Mac. The Tenant ID in step 2 is required.
        """,
        steps: [
            GuideStep(
                text: """
                In the Azure portal, click **Create a resource**, search for **Azure Bot** and click **Create**. \
                **Bot handle**: `sereno-approvals`. **Pricing tier**: **Free (F0)**. **Type of App**: **Single \
                Tenant**. **Creation type**: **Create new Microsoft App ID**. Click **Review + create**, then \
                **Create**.
                """,
                opens: [
                    GuideLink(title: "Azure portal", url: "https://portal.azure.com/"),
                ]
            ),
            GuideStep(
                text: """
                Open the new bot, then **Configuration**. Paste the address below into **Messaging endpoint** \
                and click **Apply**. Copy the **Microsoft App ID** and the **App Tenant ID** into Sereno.
                """,
                copies: [
                    GuideCopy(label: "Messaging endpoint", value: "https://{host}/approvals/teams"),
                ],
                fields: [.appID, .tenantID],
                required: true
            ),
            GuideStep(
                text: """
                Still on **Configuration**, click **Manage Password**, then **New client secret**, and click \
                **Add**. Copy the secret's **Value** (not its ID) and paste it below. It is shown only once.
                """,
                credential: GuideCredential(name: "teams_approvals", kind: .custom),
                required: true
            ),
            GuideStep(
                text: """
                Open **Channels**, choose **Microsoft Teams**, accept the terms and click **Apply**.
                """
            ),
            GuideStep(
                text: """
                Open the Teams **Developer Portal**, click **Apps** › **New app**, name it "Sereno", and under \
                **App features** add a **Bot** that uses your existing bot's App ID, for the **Team** scope. \
                Then choose **Publish** › **Download the app package**.
                """,
                opens: [
                    GuideLink(title: "Teams Developer Portal", url: "https://dev.teams.microsoft.com/apps"),
                ]
            ),
            GuideStep(
                text: """
                In Teams, open **Apps** › **Manage your apps** › **Upload an app** and choose the package. Add \
                it to the team where questions should appear. Sereno's channel status changes from "Install the \
                bot in a team to finish" to "Ready" once Teams says hello. If uploading is not allowed, your \
                Teams admin has to allow custom apps.
                """,
                required: true
            ),
            GuideStep(
                text: """
                Choose who may answer: in the Microsoft Entra admin center open **Users**, choose each person \
                and copy their **Object ID** into **Who can answer** in Sereno.
                """,
                opens: [
                    GuideLink(title: "Entra admin center", url: "https://entra.microsoft.com/"),
                ],
                fields: [.whoCanAnswer]
            ),
            GuideStep(
                text: "In Sereno, turn the channel on and click **Check reachability**."
            ),
        ],
        closing: []
    )
}
