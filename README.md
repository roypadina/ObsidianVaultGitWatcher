<div align="center">

<img src="docs/AppIcon-1024.png" alt="Obsidian Vault Git Watcher app icon" width="160">

# Obsidian Vault Git Watcher

### Never leave a vault uncommitted again.

A small native **macOS** menu bar app that watches your Obsidian vaults (or any git
repositories) and reminds you to commit and push once you've stopped editing. One app,
one menu bar icon, any number of vaults, each with its own schedule.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-555555?logo=apple&logoColor=white)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![CI](https://github.com/roypadina/ObsidianVaultGitWatcher/actions/workflows/ci.yml/badge.svg)](https://github.com/roypadina/ObsidianVaultGitWatcher/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/roypadina/ObsidianVaultGitWatcher?logo=github)](https://github.com/roypadina/ObsidianVaultGitWatcher/releases/latest)
[![Homebrew](https://img.shields.io/badge/Homebrew-roypadina%2Ftap-FBB040?logo=homebrew&logoColor=white)](https://github.com/roypadina/homebrew-tap)
[![Website](https://img.shields.io/badge/website-apps.roypadina-2F62E6)](https://apps.roypadina.synology.me/apps/obsidian-vault-git-watcher/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg?logo=opensourceinitiative&logoColor=white)](LICENSE)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-support-F16061?logo=ko-fi&logoColor=white)](https://ko-fi.com/roypadina)
[![PRs welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](CONTRIBUTING.md)
[![Stars](https://img.shields.io/github/stars/roypadina/ObsidianVaultGitWatcher?style=social)](https://github.com/roypadina/ObsidianVaultGitWatcher/stargazers)

<br>

<img src="docs/demo.gif" alt="Demo: a badge appears on the menu bar icon, the panel shows each vault's state, a reminder dialog lists the changed files, and typing a message and clicking Commit commits and pushes" width="720">

<br>

<img src="docs/screenshots/vaults.png" alt="Settings, Vaults page: five vaults with their live status (3 files uncommitted, clean, snoozed, not watched, 2 commits not pushed) and the selected vault's settings" width="640">

</div>

---

## Features

- **Reminds you at the right moment.** It waits until a vault has been quiet for a while
  (default 1 hour), so there's no nag mid-edit, then shows a reminder with the changed
  files, a commit message field and **Commit**, **Snooze** and **Skip** buttons.
- **Daily fallback.** Dismiss a reminder and the next one comes at your daily reminder time
  (default 10:00, every day, or only the days you pick). Missed it while the Mac was asleep?
  It shows up on wake.
- **One look says if everything is backed up.** Click the menu bar icon for a small panel: one
  card per vault with its uncommitted files, unpushed commits, last commit and last push, and the
  buttons to deal with them.
- **Commit & push in one click**, from the reminder, the panel or the menu. An empty message uses
  your template (`Vault update {date}` by default). A failed push is reported on its own:
  the commit still lands, and the vault's card says in plain words what went wrong, with a
  **Push** button.
- **Snooze or skip.** Snooze for 1 or 3 hours (your choice of options), a custom number of
  hours or until the next reminder time. Skip ignores exactly this set of changes until
  something changes again.
- **Any number of vaults**, each with its own settings: quiet period, reminder time and days,
  dialog or notification banner, snooze options, message template, what to stage, ignored
  paths, push on or off, remote and branch.
- **Live status** in the menu bar, the panel and Settings: clean, files uncommitted, snoozed, skipped,
  or an error such as a missing folder or unpushed commits.
- **Native Settings window** (⌘,). Every change saves and applies immediately.
- **Lightweight.** FSEvents and exact timers, no polling. Nothing else to install but `git`.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/panel-dark.png"><img src="docs/screenshots/panel-light.png" alt="The panel: 3 of 4 not backed up, then a card for each vault with its state, last commit and push, and buttons such as Commit and Push, Snooze and Skip" width="400"></picture>
  &nbsp;&nbsp;
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/reminder-dark.png"><img src="docs/screenshots/reminder.png" alt="The reminder dialog: changed files, a commit message field, a snooze picker and the Skip, Snooze and Commit buttons" width="340"></picture>
</p>

<p align="center">
  <img src="docs/screenshots/general.png" alt="Settings, General page: launch at login, menu bar icon, log file, config export and import, usage data, About" width="480">
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menubar-dark.png"><img src="docs/screenshots/menubar-light.png" alt="The menu bar icon in its five states: clean, files uncommitted, error, snoozed and skipped" width="480"></picture>
</p>

## Install

```bash
brew install --cask roypadina/tap/obsidian-vault-git-watcher
```

## Requirements

macOS 14 Sonoma or later · Apple Silicon and Intel (universal binary)

Also needs `git` (the Xcode command line tools: `xcode-select --install`).

### First launch

**Not notarized.** The app is self-signed with a stable identity, so permissions survive
updates, but it has no paid Apple Developer ID, so macOS may block the first launch
("Apple could not verify…"). Open **System Settings → Privacy & Security**, scroll down and
click **Open Anyway** (right-click → Open no longer works on macOS 15+), or clear quarantine
once:

```bash
xattr -dr com.apple.quarantine /Applications/ObsidianVaultGitWatcher.app
```

Or download `ObsidianVaultGitWatcher.zip` from the
[latest release](https://github.com/roypadina/ObsidianVaultGitWatcher/releases/latest), unzip it
and move `ObsidianVaultGitWatcher.app` to `/Applications`. To build it yourself, see
[Build from source](#build-from-source).

**Updating:** `brew upgrade --cask obsidian-vault-git-watcher`, then quit the app from its menu
and open it again (the running copy keeps the old version until it restarts).

## Usage

1. Open the app. The first time, a **Welcome** window explains what it does and where the
   icon is, and has the launch-at-login switch. Click **Open Settings** to go to the
   **Vaults** page. (Open it again any time from Settings → General → **Welcome Guide…**.)
2. Click **+** and choose your vault folder. It must be the top folder of a git repository
   with a remote (`git init` and `git remote add origin <url>` first if it isn't).
3. That's it. The menu bar icon shows the most urgent state across your vaults:

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menubar-dark.png"><img src="docs/screenshots/menubar-light.png" alt="Menu bar icon states, left to right: clean, changes pending, error, snoozed, skipped" width="348"></picture>
</p>

Left to right: clean, changes waiting for a reminder, error (missing folder, not a repo,
commits not pushed), snoozed, skipped.

**Click** the icon for the panel. Its first line says whether everything is backed up; each vault's
card has **Commit & Push…**, **Snooze**, **Skip** and **Push** when they apply, a button that opens it in
Obsidian, and **⋯** with the rest. The arrow keys move between the cards, Return presses the card's main
button, Space opens its **⋯** menu, ⌘R checks again and Esc closes the panel.

**Right-click** (or Control-click) the icon for the menu. It has one submenu per vault ("Notes — 3 files
uncommitted") with **Commit & push…**, **Snooze**, **Skip these changes**, **Push**, **Open
vault folder**, **Open in Obsidian** and **Vault Settings…**, then **Check for Updates…**, **Notification History** (⌘Y), **Settings…** (⌘,),
**Report a Bug…**, **Request a Feature…**, **About**, **Support on Ko-fi ☕** and **Quit Obsidian Vault Git Watcher**.

While Settings, About or Welcome is open, the app also shows in the Dock and gets a normal
menu bar (About, Settings…, Hide, Quit, Window, and Help, which opens the
[wiki](https://github.com/roypadina/ObsidianVaultGitWatcher/wiki)), so the window can't get
lost behind other apps. It goes back to menu bar only when you close it.

### Settings

**Vaults** page: the list on the left shows every vault with its live status and a checkbox
to watch it or not without removing it. **+** adds a vault (only a git repository with a
remote is accepted), **−** or Delete removes one after a confirmation (the folder and its
git history are never touched), drag or right-click to reorder. On the right, the selected
vault's settings:

| Setting | Default |
|---|---|
| Name (shown in the menu and dialogs) | folder name |
| Folder (Show in Finder, Change…) | |
| Obsidian vault name (for Open in Obsidian) | open the folder with the Obsidian app |
| Remind after N minutes without changes | 60 |
| Daily reminder time, and the days it may remind | 10:00, every day |
| Remind with a dialog or a notification banner | dialog |
| Snooze options (hours) | 1, 3 |
| Commit message template (`{date}` `{time}` `{files}` `{vault}`) | `Vault update {date}` |
| Stage all changes, or only files git already tracks | all |
| Ignored paths (relative to the vault, `*` and `**` work) | `.obsidian/workspace*.json`, `.stversions`, `.stfolder` |
| Push after committing; remote and branch | on; the branch's upstream |

A field that doesn't validate shows the problem under it and isn't saved until fixed.

**General** page: launch at login, the menu bar icon (always, or only when a vault needs
attention; optional count of uncommitted files), the log file, the config file with
**Export…** / **Import…**, and About, where **Welcome Guide…** reopens the welcome window.

More in the [wiki](https://github.com/roypadina/ObsidianVaultGitWatcher/wiki): every setting,
the config file format, troubleshooting and the FAQ.

## What gets committed

The commit action stages **everything** in the vault (`git add -A`): new, changed and
deleted files, minus the vault's ignored paths and whatever its `.gitignore` excludes.

> [!WARNING]
> **Never keep secrets (API keys, passwords, tokens) in a vault you let this app commit.**
> They end up in the git history and on your remote, and removing them later means
> rewriting history.

Two settings narrow what is staged: **Ignored paths** (changes there never trigger a
reminder and are never committed) and **Stage: only files git already tracks**
(`git add -u`: new files are left out until you add them yourself).

## Permissions

None to grant up front. macOS may ask once whether the app can access a folder (for example
when a vault lives in Documents or iCloud Drive), because it runs `git` there. Pushing uses
your normal git setup (SSH keys or the credential helper); the app never sees or stores
credentials.

## Limitations

- The reminder is a dialog or a banner (the app's own card at the top right); the banner goes after a
  while (the icon and the panel keep showing the vault).
- After `brew upgrade` the running copy keeps the old version until you quit and reopen it.
- One app instance watches every vault; it does not merge, pull or resolve conflicts. While a
  file still has conflict markers (`<<<<<<<`), or during a rebase, it refuses to commit and says what to do.
- Nothing is pushed while a merge, rebase, cherry-pick or revert is running.
- A push that prints no progress for 5 minutes is stopped and reported; your commits stay on your Mac and you can push
  again. A slow upload that keeps moving is not cut off. A `pre-push` hook or a sign-in prompt that stays silent that
  long counts as stuck.
- Not affiliated with Obsidian. It works with any git repository.

## Privacy

Your vaults are read and committed on your Mac only. The app's own network calls are: the update
check (if enabled, it downloads the release feed from GitHub once a day, sending nothing about you), one anonymous usage report a day
(on by default, see below), and a bug report or feature request when you send one. The other traffic
is the `git push` you configure, to your own remote.

Notification History is a file on your Mac, `notices.jsonl` beside the config file. It holds the vault's name as the app shows it, the kind of
notice, times and what you clicked. It never holds commit messages, file names, paths, remotes or what git said. With a config file inside a
watched vault the history stays in memory only, so that it never becomes a change of the vault.

**Usage data (on by default).** Once a day the app sends one anonymous report, so I can see which
versions and features are used and what to fix next. It never holds vault names, paths, remote URLs,
commit messages or anything that identifies you. It holds:

- a random ID made on your Mac (not tied to you, your Mac or your Apple ID), the day, the app version and build, the macOS major version (for example 27), Apple Silicon or Intel, and your language;
- how long ago the app was installed, in ranges (0, 1, 2–7, 8–30, 31–90, 91+ days);
- which of my other apps are installed on this Mac: only their names, checked against a fixed list of my apps (for example MeetAlert or PullPing);
- which features are on: booleans, choices and count ranges (0, 1–2, 3–5, 6–10, 11+), such as how many vaults you watch, whether they push, banner or dialog reminders, launch at login and update checks, and whether any vault has a name, a changed reminder time, days, snooze options, commit message or ignore list, and whether the quiet time is the default, shorter, longer or mixed ([the full list](App/Feedback.swift), `usageSettings()`);
- how the app was installed (Homebrew, downloaded into Applications, or elsewhere; found from Homebrew's folder names and links, no file is read) and Sparkle's update settings (automatic install on/off, whether you skipped a version);
- counts since the last report: launches, launches after a run that did not quit normally (a crash, force quit or power loss), Settings opened by you, reminders shown, commits, pushes, snoozes, skips and git failures, and which button you chose on the feedback and Ko-fi cards.

The complete list of fields is one function: `UsageData.report` in [UsageData.swift](App/UsageData.swift).
The report goes through a small relay I run on Cloudflare, which stores it (without your IP address) and
forwards it to [TelemetryDeck](https://telemetrydeck.com) (EU-hosted, built for privacy). Neither stores
your IP address. The first report waits at least 24 hours after you install or update to a version that has the switch.

**Turn it off:** Welcome, Settings → General → Usage Data, or
`defaults write com.roypadina.ObsidianVaultGitWatcher usageDataEnabled -bool false`. Off deletes the random ID and any
counts not yet sent, and nothing more is sent.

**Bug reports and feature requests** you send from the app (**Report a Bug…** and **Request a Feature…** in the
menu, or **Report a Bug** and **More** in the panel) go through the same relay and become public GitHub issues. They hold what you type, the app and Mac details
shown under the checkbox (app and macOS version, Apple Silicon or Intel, how many vaults are set up and watched, launch at login
on/off, where git is installed; ticked by default, untick to leave them out) and, only if you tick it, the recent log reduced to
fixed phrases with their times: app started (with how many vaults it watches), launch at login on or off, config file reloaded,
a reminder shown (banner or dialog, with the number of files), or a commit or push failed. Never a vault name, path, remote URL or git
message. Source builds (without the release relay) open GitHub in your browser instead and send nothing.

## Updating

In **Settings → General → Updates**, choose when a pop-up tells you about a new version: **When it is out**, **Once a week** or **Never**. A new version always shows in Settings and the menu. Turn off **Check for new versions every day** to stop the checks. Use **Check for Updates…** to check now. An in-app
update needs no `xattr` step. Homebrew users can also run `brew upgrade --cask obsidian-vault-git-watcher`.

Drag a vault pop-up to move it. Use **Snooze** to see a failure or reminder again in 15 minutes, an hour or four hours if it still needs attention.

**Notification History** (⌘Y, in the menu and the panel's **More**) lists every pop-up and reminder with what happened to it, and why
one was not shown. A button there works only while the same problem or the same changes are still there; otherwise a line says why not.
**Settings → General → Notifications** sets how many days it keeps (7 at first, 1 to 365); a shorter time first says how many entries that deletes.

Choose **Copy for Agent** from a vault’s menu, failure pop-up or reminder to paste the event and read-only Git commands into an agent session.

## Build from source

```bash
git clone https://github.com/roypadina/ObsidianVaultGitWatcher.git
cd ObsidianVaultGitWatcher
./install.sh
```

`install.sh` builds the app with `swiftc` (no Xcode project; it downloads Sparkle and the app's [design package](https://github.com/roypadina/PadinaDesignSystem) once),
installs it to `/Applications`, installs the LaunchAgent and starts it. Re-run it after every
change. `./build.sh` alone builds `build/ObsidianVaultGitWatcher.app` without installing;
`./build.sh dist` also makes the release zip. A build you make yourself isn't quarantined, so
Gatekeeper doesn't prompt.

`--selftest` runs the test suite (scheduling, config, every vault setting, against throwaway
git repos). Details, debug flags and how to test against a throwaway config are in
[Building from source](https://github.com/roypadina/ObsidianVaultGitWatcher/wiki/Building-from-source).

## Uninstall

```bash
brew uninstall --zap --cask obsidian-vault-git-watcher
```

`--zap` also removes the config, state files, log and the LaunchAgent. Without Homebrew: quit
the app, then

```bash
launchctl bootout gui/$(id -u)/com.roypadina.obsidian-vault-git-watcher
rm -f ~/Library/LaunchAgents/com.roypadina.obsidian-vault-git-watcher.plist
rm -rf /Applications/ObsidianVaultGitWatcher.app "$HOME/Library/Application Support/ObsidianVaultGitWatcher"
```

## Feature requests and contributions

Have an idea for Obsidian Vault Git Watcher? Use **Request a Feature…** in the menu bar menu (no GitHub account needed), or [request a feature](https://github.com/roypadina/ObsidianVaultGitWatcher/issues/new?template=feature_request.yml) and say what you're trying to do; that matters more than the exact feature. Found a bug? Use **Report a Bug…** in the same menu, or [report it](https://github.com/roypadina/ObsidianVaultGitWatcher/issues/new?template=bug_report.yml).

Code is welcome too: small, focused pull requests, and an issue first for anything bigger. See [CONTRIBUTING.md](CONTRIBUTING.md).

Tipped on [Ko-fi](https://ko-fi.com/roypadina)? Add your Ko-fi name to the request and it goes to the front of my queue. It's a thank-you, not a purchase: no promise on what ships or when.

## More Mac apps by Roy

Free, open-source Mac menu-bar apps and terminal tools, all on one site: **[apps.roypadina.synology.me](https://apps.roypadina.synology.me/)**.

- [VaultBar](https://apps.roypadina.synology.me/apps/vaultbar/) — Your encrypted vaults, one click from the menu bar.
- [MeetAlert](https://apps.roypadina.synology.me/apps/meetalert/) — Meeting alerts you can't miss: a popup that stays, a phone push that escalates.
- [Window Organizer](https://apps.roypadina.synology.me/apps/window-organizer/) — Clear the desk in one keystroke.
- [LanGuard](https://apps.roypadina.synology.me/apps/languard/) — Wi-Fi off when you're wired. Back on when you're not.

## Support

If Obsidian Vault Git Watcher keeps your notes safely pushed, you can support its development —
it's optional and always appreciated.

Once in a while, Obsidian Vault Git Watcher asks too. A small receipt card shows up a few seconds after a vault it reminded you about is back in sync. It only appears after more than 15 reminders have been resolved, and at most 3 times a year. "Ask me in 2 weeks" snoozes it, and "Nope, don't ask again" keeps it away until the next major version. If a reminder or window of the app opens while the card is still open, the Mac sleeps or locks, there is no input for 2 minutes, or you leave it unanswered for 5 minutes, it closes and counts as a snooze. It never takes keyboard focus.

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/roypadina)

A ⭐ on the repo helps just as much.

## License

[MIT](LICENSE) © Roy Padina
