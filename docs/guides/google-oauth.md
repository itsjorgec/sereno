---
section: Guides
order: 3
---

# Connect Sereno to Gmail with a Google sign-in

This guide takes you from nothing to a Flow that checks your Gmail inbox every morning and notifies you. It is the
end-to-end check for ADR 0035 (OAuth 2.0 credentials). Everything here is done by you, in your browser and in
Sereno; nothing is automated and no agent ever signs in for you. Budget 20 minutes for the Google part.

Why Google needs all this: Gmail only talks to apps that sign in with OAuth 2.0, and Google wants every such app to
have its own "client" registered in a Google Cloud project. Sereno does not ship one (ADR 0035 §3), so you create a
project that belongs to you. Nothing in it costs money.

## Part 1 — Google Cloud, once

Google's wording changes from time to time. The bold words below are what Google shows today; if a button reads
slightly differently, take the one that means the same. Each step says what you should see, and a screenshot of that
screen goes under it.

1. Go to <https://console.cloud.google.com/> and sign in with the Google account whose inbox you want to read. Click
   the **project picker** at the top of the page (it shows the current project or "Select a project").
   You should see: a dialog listing your projects, with a **New project** button at its top right.
   <!-- screenshot 01-project-picker.png: the Google Cloud project picker dialog with the New project button -->
2. Click **New project**. Under **Project name** type "Sereno" (any name works), leave **Organization** and
   **Location** as they are, and click **Create**.
   You should see: the form with the name "Sereno" typed in; after Create, a notice that the project exists.
   <!-- screenshot 02-new-project.png: the New project dialog with the name "Sereno" typed in -->
3. Make sure the project picker now shows "Sereno", then open **APIs & Services → Library**, search for
   "Gmail API", open the result and click **Enable**.
   You should see: the Gmail API page with a **Manage** button where **Enable** was (it takes a few seconds).
   <!-- screenshot 03-gmail-api-enable.png: the Gmail API page in the Library with the Enable button -->
4. Set up the consent screen: **APIs & Services → OAuth consent screen**. Google now calls this area **Google Auth
   Platform**; if you see a **Get started** button, click it. Under **App Information** type "Sereno" as the **App
   name** and pick your own address as the **User support email**, then continue to **Audience** and pick
   **External**. Under **Contact Information** enter your own email. Agree to the policy and click **Create**.
   Leave the scopes empty; Sereno asks for the scope itself when you sign in.
   You should see: the Branding form filled in with "Sereno" and your email.
   <!-- screenshot 04-branding.png: the consent screen's Branding form with the app name "Sereno" and the
   support email chosen -->
5. Open **Audience** in the left menu (**Google Auth Platform → Audience**). Check that **User type** says
   **External**. Under **Test users** click **Add users**, type your own Gmail address and **Save**.
   You should see: your address in the Test users list, and the publishing status **Testing**.
   <!-- screenshot 05-audience-test-users.png: the Audience page with user type External and your own address in
   the Test users list -->
6. Publish the app. On the same **Audience** page click **Publish app** and confirm. Google calls the new status
   **In production**.
   Why: in the **Testing** status Google expires every sign-in after 7 days, and Sereno would show "Sign in again"
   on the credential every week. Google warns that the app is not verified and asks you to confirm; for a client
   only you use, confirming is fine. An unverified published app shows an "unverified app" warning each time you
   sign in (you click through it in Part 2) and Google caps it at 100 users, which does not matter for one person.
   Check Google's current rules on that screen.
   You should see: a confirmation dialog about publishing, then the status **In production**.
   <!-- screenshot 06-publish-app.png: the Publish app confirmation dialog on the Audience page -->
7. Open **APIs & Services → Credentials** (or **Google Auth Platform → Clients**) and click **Create credentials →
   OAuth client ID** (on the Clients page the button is **Create client**).
   You should see: the menu open with **OAuth client ID** in it.
   <!-- screenshot 07-create-credentials.png: the Credentials page with the Create credentials menu open on
   OAuth client ID -->
8. Under **Application type** choose **Desktop app**. In **Name** type "Sereno on" and your Mac's name, then click
   **Create**. The type must be Desktop app; any other type fails the sign-in.
   You should see: the form with **Desktop app** chosen and the name filled in.
   <!-- screenshot 08-application-type.png: the Create OAuth client ID form with the Application type Desktop app
   chosen -->
9. Google shows **OAuth client created**, with a **Client ID** (ends in `.apps.googleusercontent.com`) and a **Client
   secret**. Keep this window open or click **Download JSON**; you need both values in Part 2. Google calls the
   desktop secret "not confidential"; Sereno still stores it in the Keychain and never shows it again.
   You should see: the dialog with both values, each with a copy button.
   <!-- screenshot 09-client-created.png: the OAuth client created dialog showing where the Client ID and Client
   secret are (values hidden) -->

The Testing route instead: skip step 6. You can sign in right away, but while the status is **Testing** every
sign-in expires after **7 days**; Sereno then shows "Sign in again" on the credential and the Flow fails with
`credential_needs_sign_in` until you sign in again. With a Google Workspace account you can instead choose user type
**Internal** in step 4, which needs no publishing and no test users. Check Google's current rules on that screen;
they change.

## Part 2 — Sereno, the credential

1. Open **Credentials** in the sidebar and choose **Add credential**. Name: `google` (the name you will type in
   Flows). Kind: **OAuth 2.0**. Provider: **Google**. Paste the **Client ID** and the **Client secret** from Part 1.
   Scopes: Sereno fills in `https://www.googleapis.com/auth/gmail.readonly`; leave it, it only reads mail. Note
   (optional): the address this is for, so you remember later; Sereno never asks for it otherwise.
   You should see: the sheet with Kind OAuth 2.0 and Provider Google, the secret field showing dots.
   <!-- screenshot 10-add-credential.png: the Add credential sheet with Kind OAuth 2.0 and Provider Google, the
   Client ID and Client secret fields filled with dots -->
2. Choose **Save**, then **Sign in**. Your default browser opens Google's page.
   You should see: the sheet's status line reading "Waiting for the browser…" with a **Cancel** button.
   <!-- screenshot 11-waiting-for-browser.png: the credential sheet with the status line "Waiting for the
   browser…" and Cancel -->
3. In the browser, pick the Google account whose inbox you want to read (with the Testing route, the account you
   added as a test user).
   You should see: Google's **Choose an account** page.
   <!-- screenshot 12-account-picker.png: Google's Choose an account page (account names hidden) -->
4. Google says it has not verified the app. Click **Continue** (you may first have to open **Advanced** and choose
   the link that goes to Sereno). This is your own client, so this is expected.
   You should see: the warning "Google hasn't verified this app" with **Continue** or **Advanced**.
   <!-- screenshot 13-unverified-warning.png: Google's unverified app warning with the Continue button -->
5. Allow reading Gmail: tick the permission if Google shows a checkbox, then click **Continue**.
   You should see: "Sereno wants access to your Google Account", listing the permission to read your email.
   <!-- screenshot 14-gmail-permission.png: Google's permission screen asking to read your email, with the
   Continue button -->
6. The browser then shows a page from Sereno.
   You should see: "You're signed in to Sereno. You can close this window."
   <!-- screenshot 15-browser-signed-in.png: the browser page reading "You're signed in to Sereno" -->
7. Back in Sereno, the sheet's status line has changed.
   You should see: "Signed in · the token refreshes automatically".
   <!-- screenshot 16-sheet-signed-in.png: the credential sheet reading "Signed in · the token refreshes
   automatically" -->
8. Close the sheet. The credential is in the Credentials table.
   You should see: a row `google` with the kind "OAuth 2.0 · Google" and no "Sign in again" pill.
   <!-- screenshot 17-credentials-row.png: the Credentials table with the google row showing OAuth 2.0 · Google -->

If the browser shows an error about the redirect, the port or the client, re-check Part 1 step 8: the client type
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
