# One-time setup (no Mac required)

Everything below happens in a web browser. You end up with: a GitHub repo, the app building on
GitHub's macOS runners, and builds arriving in TestFlight on your iPhone.

## 1. GitHub

1. Create a **private** repository (e.g. `dolo-routes`) and push this project to it.
   (Or ask Claude to do it: "push this project to a new private repo".)
2. Create a second, empty **private** repository, e.g. `ios-certificates`. fastlane *match* stores your
   encrypted signing certificate and profile there.
3. Create a [fine-grained personal access token](https://github.com/settings/personal-access-tokens)
   with **Contents: Read and write** on `ios-certificates` only.

## 2. Apple

1. Enroll in the [Apple Developer Program](https://developer.apple.com/programs/enroll/) (paid yearly; needed for TestFlight).
2. Note your **Team ID** (Membership details page).
3. Register an App ID at [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list):
   Identifiers → **+** → App IDs → App. Bundle ID e.g. `ch.yourname.doloroutes`. No extra capabilities needed.
4. In [App Store Connect](https://appstoreconnect.apple.com) → Apps → **+ New App**: iOS, name "Dolo Routes"
   (any unique name), the bundle ID from step 3, any SKU.
5. App Store Connect → Users and Access → **Integrations → App Store Connect API** → Team Keys → **+**.
   Role **Admin** (match needs it to create certificates). Download the `.p8` file (only possible once) and note
   the **Key ID** and **Issuer ID**.

## 3. GitHub secrets & variables

Repo → Settings → Secrets and variables → Actions.

**Secrets**

| Name | Value |
|---|---|
| `ASC_KEY_ID` | Key ID from Apple step 5 |
| `ASC_ISSUER_ID` | Issuer ID from Apple step 5 |
| `ASC_KEY_P8` | The text of the `.p8` file, including the `BEGIN`/`END` lines (line breaks may get lost; that's fine) |
| `TEAM_ID` | Your Apple Team ID |
| `MATCH_GIT_TOKEN` | The token from GitHub step 3 |
| `MATCH_PASSWORD` | A long random password (keep it in your password manager) |

Optional: `MATCH_GIT_URL` if the certificates repo isn't `https://github.com/<you>/ios-certificates.git`.
Instead of `ASC_KEY_P8` and `MATCH_GIT_TOKEN` you can set the older base64 forms `ASC_KEY_P8_BASE64` and
`MATCH_GIT_BASIC_AUTHORIZATION` (see below).

**Variables**: `BUNDLE_ID` = your bundle ID, e.g. `ch.yourname.doloroutes`.

Copying the `.p8` text on an iPhone: Files → Downloads → long-press `AuthKey_….p8` → Rename → add `.txt` → open it →
long-press the text → Select All → Copy, then paste it as the secret's value. Keep the original file somewhere private:
Apple lets you download it only once.

Base64 forms (optional). Do this on your own computer; never paste keys into websites.
- Windows PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8"))`
- Linux: `base64 -w0 AuthKey_XXXX.p8`
- For the match authorization: PowerShell `[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("user:token"))`,
  Linux `printf 'user:token' | base64 -w0`

Also edit `Config/App.xcconfig` and set `APP_BUNDLE_ID` to the same bundle ID. CI overrides it anyway, but it keeps local
builds consistent.

## 4. First builds

1. Actions → **Refresh ski data** → Run workflow. This builds the Dolomites network from OpenStreetMap and commits it
   (`App/Resources/SkiData/dolomites.json`). Check the log: it prints the number of lifts and how many are reachable.
2. Actions → **CI** should go green. Download a `screenshots-…` artifact to see the app.
3. Actions → **TestFlight** → Run workflow with **bootstrap_signing ✓** (first time only). Later runs: leave it unticked,
   or just push a tag like `v0.1.0`. It builds on an Intel Mac by default, because GitHub's Apple-silicon Macs are
   often all busy; pick "Apple silicon" in the run form to use one.

## 5. Web planner (GitHub Pages)

1. GitHub Pages is free for **public** repositories (private ones need GitHub Pro). The app repo contains no secrets,
   so making it public is fine. Keep `ios-certificates` private either way. Alternative: any static host
   (Cloudflare Pages, Netlify) serving `web/dist`.
2. Repo → Settings → Pages → Source: **GitHub Actions**.
3. Run Actions → **Web planner**. The site appears at `https://<you>.github.io/<repo>/`.
4. Add a repository **variable** `WEB_PLANNER_URL` with that address (ending in `/`). The next TestFlight build then
   shares routes as web links that anyone can open; without it the app shares `doloroutes://` links that only work
   for people who have the app.
5. On iPhone: open the site in Safari → Share → **Add to Home Screen** for an offline-capable planner.

## 6. Install

1. App Store Connect → your app → **TestFlight**. The build appears after Apple's processing.
2. **Internal testing** (you, plus friends added as users in App Store Connect): create a group, add testers, add the build.
   **External testing** (friends by e-mail or public link): create an external group. The first build of each version
   goes through a short Beta App Review.
3. Install **TestFlight** from the App Store on each iPhone and accept the invite.

## Troubleshooting

- *match: "Could not create certificate"*: the API key needs the Admin role, or you hit Apple's limit on distribution
  certificates. Revoke an unused one at developer.apple.com.
- *"No profiles for … were found"*: run the TestFlight workflow once with bootstrap_signing ticked.
- *Build number already used*: the lane asks TestFlight for the latest number; re-run the workflow.
- *Ski data workflow fails with "only N lifts"*: Overpass was busy or returned partial data. Re-run later.
