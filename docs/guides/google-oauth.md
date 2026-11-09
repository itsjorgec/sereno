# Connect Sereno to Gmail with a Google sign-in

This guide takes you from nothing to a Flow that checks your Gmail inbox every morning and notifies you. It is the
end-to-end check for ADR 0035 (OAuth 2.0 credentials). Everything here is done by you, in your browser and in
Sereno; nothing is automated and no agent ever signs in for you. Budget 20 minutes for the Google part.

Why Google needs all this: Gmail only talks to apps that sign in with OAuth 2.0, and Google wants every such app to
have its own "client" registered in a Google Cloud project. Sereno does not ship one (ADR 0035 §3), so you create a
project that belongs to you. Nothing in it costs money.

## Part 1 — Google Cloud, once

1. Go to <https://console.cloud.google.com/> and sign in with the Google account whose inbox you want to read.
2. Create a project (the project picker at the top → **New project**). Call it anything, for example "Sereno".
3. Turn on the Gmail API: **APIs & Services → Library**, search "Gmail API", **Enable**.
4. Set up the consent screen: **APIs & Services → OAuth consent screen** (Google now also calls this **Google Auth
   Platform → Branding / Audience**).
   - App name "Sereno", your email as the support and developer contact.
   - User type (Audience): **External**.
   - Under **Test users**, add your own Gmail address. While the app stays in "Testing", only test users can sign
     in, which is what you want.
   - Scopes: you can leave this empty; Sereno asks for the scope itself when you sign in.
5. Create the client: **APIs & Services → Credentials → Create credentials → OAuth client ID**.
   - Application type: **Desktop app**. Name it "Sereno on <your Mac>".
   - Google shows a **Client ID** (ends in `.apps.googleusercontent.com`) and a **Client secret**. Keep this window
     open or download the JSON; you need both in the next part. Google calls the desktop secret "not confidential";
     Sereno still stores it in the Keychain and never shows it again.

Know before you start: while the project's publishing status is **Testing**, Google makes every sign-in expire
after **7 days**. Sereno will then show "Sign in again" on the credential and the Flow fails with
`credential_needs_sign_in` until you sign in again. If that gets old, **Publish app** on the consent screen (Google
shows an "unverified app" warning during sign-in, which is fine for your own use) or, with a Google Workspace
account, choose user type **Internal**. Check Google's current rules on that screen; they change.

## Part 2 — Sereno, the credential

1. Open **Credentials** in the sidebar and choose **Add credential**.
2. Name: `google` (the name you will type in Flows). Kind: **OAuth 2.0**. Provider: **Google**.
3. Paste the **Client ID** and the **Client secret** from Part 1.
4. Scopes: Sereno fills in `https://www.googleapis.com/auth/gmail.readonly`. Leave it; it only reads mail.
5. Note (optional): the address this is for, so you remember later. Sereno never asks for it otherwise.
6. **Save**, then **Sign in**. Your browser opens Google's page. Pick the account you added as a test user, accept
   the "unverified app" screen (**Continue**), and allow reading Gmail. The browser then shows "You're signed in
   to Sereno. You can close this window." and the sheet reads "Signed in · the token refreshes automatically".

If the browser shows an error about the redirect, the port or the client, re-check Part 1 step 5: the client type
must be **Desktop app**. If Sereno says port 8644 is in use, quit the app that uses it and press Sign in again.

## Part 3 — the Flow

Build this in a new Flow called "Store emails". Replace `store@example.com` with the sender you care about and the
words in parentheses with your keywords. Gmail's own search does the filtering, so the Flow stays small.

| # | Action | What to set |
|---|---|---|
| 1 | Schedule | Daily at 08:00 |
| 2 | HTTP Request, slug `list` | GET `https://gmail.googleapis.com/gmail/v1/users/me/messages` · Query `q` = `from:store@example.com subject:(sale OR discount OR order) newer_than:1d`, `maxResults` = `20` · Header `Authorization` = `Bearer {{ credentials.google }}` · Fail on status `4xx,5xx` |
| 3 | Condition | `{{ list.body.resultSizeEstimate }}` `>` `0` |
| 4 | HTTP Request, slug `newest` (on the true port) | GET `https://gmail.googleapis.com/gmail/v1/users/me/messages/{{ list.body.messages[0].id }}` · Query `format` = `metadata`, `metadataHeaders` = `Subject` · same `Authorization` header |
| 5 | Store | Table `store_emails`, mode upsert on `message_id`, each `{{ list.body.messages }}`, row `{ "message_id": "{{ item.id }}", "thread_id": "{{ item.threadId }}", "seen_at": "{{ now }}" }` |
| 6 | Notify | Title "Store emails" · Body `{{ list.body.resultSizeEstimate }} new since yesterday. Newest: {{ newest.body.snippet }}` |

Wire 1 → 2 → 3, then 3's **true** port → 4 → 5 → 6. Leave the false port empty: a day with no mail does nothing.

Test it: select the `list` action and use **Test this action**. The runs drawer shows the request with the token
hidden as `•••• (credentials.google)` and the response body with your message ids. Then enable the Flow.

What you should see over time: the credential's **Last used** updates each morning; the Edit sheet says when the
token was last refreshed (about once an hour of use, which for a daily Flow means every run). If a run fails with
`credential_needs_sign_in`, open Credentials, choose **Sign in again**, and the next run recovers. Nothing from Gmail
leaves your Mac except the requests this Flow makes.

## Asking a model about the emails

Out of scope for this guide. ADR 0035 covers only the sign-in; a model step is a later decision.
