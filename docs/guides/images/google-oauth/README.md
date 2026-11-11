# Screenshots for the Google sign-in guide

The owner takes every Google screenshot himself, by following `docs/guides/google-oauth.md` with his own account;
agents never sign in to Google or open a Google page. The Sereno sheet shots come from the running app after OA.3.

Conventions:

- PNG, Retina (2x), cropped to the panel that matters, at most 1600 px wide.
- Nothing personal visible: no account chip, email address, project number, client id, client secret or Mac name.
  Crop or blur them.
- File names exactly as in the table; the guide has a matching `<!-- screenshot NAME: … -->` slot for each.

| File | Screen | Must show | Hide |
|---|---|---|---|
| `01-project-picker.png` | Google Cloud project picker dialog | The dialog and its **New project** button | Account chip, other project names |
| `02-new-project.png` | New project dialog | Project name "Sereno" typed in, **Create** | Account chip, organization name |
| `03-gmail-api-enable.png` | Library page for Gmail API | The **Enable** button | Account chip, project number |
| `04-branding.png` | Consent screen, Branding form | App name "Sereno", support email chosen | Email address, account chip |
| `05-audience-test-users.png` | Audience page | User type External, Test users list with one entry | Email addresses, project number |
| `06-publish-app.png` | Publish app confirmation | The dialog and its confirm button | Account chip, project number |
| `07-create-credentials.png` | Credentials page, Create credentials menu | **OAuth client ID** in the open menu | Account chip, project number |
| `08-application-type.png` | Create OAuth client ID form | Application type **Desktop app** chosen | Account chip, Mac name in the name field |
| `09-client-created.png` | OAuth client created dialog | Where the Client ID and Client secret are, **Download JSON** | Both values (blur), account chip |
| `10-add-credential.png` | Sereno, Add credential sheet | Kind OAuth 2.0, Provider Google, id and secret fields filled with dots | Real values, Mac name |
| `11-waiting-for-browser.png` | Sereno, sheet while signing in | "Waiting for the browser…" and **Cancel** | Real values, Mac name |
| `12-account-picker.png` | Google, Choose an account | The page layout | Account names and addresses |
| `13-unverified-warning.png` | Google, unverified app warning | The warning and **Continue** / **Advanced** | Account chip, email address |
| `14-gmail-permission.png` | Google, permission screen | The Gmail read permission and **Continue** | Account chip, email address |
| `15-browser-signed-in.png` | Browser, Sereno's callback page | "You're signed in to Sereno" | Browser tabs, other pages |
| `16-sheet-signed-in.png` | Sereno, sheet after sign-in | "Signed in · the token refreshes automatically" | Real values, Mac name |
| `17-credentials-row.png` | Sereno, Credentials table | The `google` row with "OAuth 2.0 · Google" | Other credentials' names, Mac name |

When you land the files: replace each `<!-- screenshot NAME: … -->` comment (it may span two lines) with
`![alt text](images/google-oauth/NAME)`, using the comment's text as the alt text, and delete the comment.
