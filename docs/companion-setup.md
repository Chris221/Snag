# Snag Companion: setup steps for Chris

The things only Chris can do for the Snag Companion work (design:
[2026-12-20-snag-companion-design.md](superpowers/specs/2026-12-20-snag-companion-design.md)).
Claude adds to this list when something new comes up. Tick items off as you go.

Nothing here blocks the start: Snag and the site can be built first. The items marked **before the
first app release** are needed before the app's release workflow can run.

## The new app repo: Chris221/SnagCompanion

The repo exists (private, created 2026-12-20): https://github.com/Chris221/SnagCompanion.

- [x] **Updater signing key** (before the first app release). This key signs every self-update; the
  app only installs updates signed with it. Never paste the key file or its password into a chat.
  1. Make the key. In PowerShell (if npx asks to install `@tauri-apps/cli`, say yes):
     ```powershell
     npx @tauri-apps/cli signer generate -w "$env:USERPROFILE\.tauri\snag-companion.key"
     ```
     It asks for a password twice. It writes two files to `C:\Users\Chris\.tauri\`:
     `snag-companion.key` (private) and `snag-companion.key.pub` (public).
  2. Back it up. Open the private key in Notepad:
     ```powershell
     notepad "$env:USERPROFILE\.tauri\snag-companion.key"
     ```
     It's one line of text. In your password manager make a new secure note (or login item) named
     "Snag Companion update key", paste that line into it, and put the password in the same item.
     Close Notepad without changing anything. If the key is ever lost, no installed copy can
     update again: everyone would have to reinstall by hand.
  3. Put the key in the repo's secrets. Easiest with the GitHub CLI; the first command reads the
     file for you, the second asks for the password (what you type is hidden):
     ```powershell
     (Get-Content "$env:USERPROFILE\.tauri\snag-companion.key" -Raw).Trim() | gh secret set TAURI_SIGNING_PRIVATE_KEY -R Chris221/SnagCompanion
     ```
     ```powershell
     gh secret set TAURI_SIGNING_PRIVATE_KEY_PASSWORD -R Chris221/SnagCompanion
     ```
     Or on the website: the repo → Settings → Secrets and variables → Actions → New repository
     secret, once for each name, pasting the key's one line and the password.
     Check with `gh secret list -R Chris221/SnagCompanion`: both names should be listed.
  4. Tell Claude it's done. Claude reads `snag-companion.key.pub` itself (the public key is not
     secret; it goes into the app so the app can check signatures) and never opens the private key.
- [ ] **Site upload token** (before the first app release). Not possible yet: the site doesn't
  have upload tokens until its part is deployed. Claude will tell you when it is. Then, on
  bugs.chrissiena.com, Settings → tokens, make an **upload** token named "SnagCompanion
  releases" and add it as the repo secret `BUGS_UPLOAD_TOKEN`.
- [x] **Dependabot**: alerts and security updates on (done 2026-12-20; Claude adds `dependabot.yml`).
- **Ruleset on main**: Claude sets it up (pull request required, the CI checks required, admin
  bypass) once the app's CI has run once and the check names exist. Nothing for you to do.

### Runners

- For now the workflows run on GitHub's Windows runner. Private repos use Actions minutes, and
  Windows minutes count double.
- In progress 2026-12-20: a separate session ("SnagCompanion Runner") is registering the runner
  (`C:\actions-runner-snag-companion`, service as SYSTEM, labels self-hosted, Windows, X64, tauri),
  told how the workflows build. Leave `WINDOWS_RUNNER` unset until it shows Online.
- The workflows read the repo variable `WINDOWS_RUNNER`. When your other computer's runner is up:
  - [ ] Install Rust (rustup), Node LTS, the Visual Studio C++ Build Tools and WebView2 on it.
  - [ ] Register it as a runner for Chris221/SnagCompanion with an extra label, e.g. `tauri`.
  - [ ] Set the repo variable `WINDOWS_RUNNER` to `["self-hosted","Windows","tauri"]` (Settings →
    Secrets and variables → Actions → Variables). Removing the variable goes back to GitHub's
    runner.
- macOS and Linux builds (later, not planned yet) would add a macOS and a Linux runner in the same
  way. A Mac build that opens without warnings also needs an Apple Developer account (Chris has one)
  to sign and notarize it.

## The site: Chris221/addon-bugs

- [ ] **Bigger uploads on the host** (before the first app release). An installer is several MB,
  above PHP's usual limits. cPanel → Select PHP Version → Options: set `upload_max_filesize` and
  `post_max_size` to at least `64M`.
- Deploys stay as today (Actions → Deploy, target `all`); the new database tables are made by the
  deploy's migration step. Nothing to add to `config.php`.

## Snag: Chris221/Snag

- Nothing new. Snag releases as before (`release/X` pull request, then tag `vX`).

## Your PC

- [ ] On first install Windows SmartScreen warns about an unsigned app: More info → Run anyway.
  Updates after that install quietly.
- [ ] In the app: sign in, then Settings → turn on **Get test versions**, so drafts reach you
  before you make them live.
