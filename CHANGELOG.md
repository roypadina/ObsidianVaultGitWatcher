# Changelog

All notable changes to Obsidian Vault Git Watcher are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.8.0] - 2026-12-31

### Added
- Choose when a pop-up tells you about a new version: when it is out, once a week or never. The menu and Settings always show it, with the changes of every version you missed.
- Move update pop-ups or ask to be reminded later.
- Drag vault pop-ups to move them. Snooze failures and reminders for 15 minutes, an hour or four hours.

## [0.7.2] - 2026-12-30

### Added
- The Welcome window lets you turn off anonymous usage data.

### Fixed
- A bug report or feature request you have typed but not sent is back when you open the window again after a quit, an update or a crash. It is kept only on this Mac.

## [0.7.1] - 2026-12-28

### Fixed
- Long vault names and messages can be read in full in the pop-ups: two lines before a closed one cuts them, all of it when open, and the arrow only when there is more to see.
- A push that gets stuck no longer shows "Pushing…" for ever: after 5 minutes with no progress it is stopped and says so, your commits stay safe, and you can push again. A slow upload that keeps moving is not cut off.
- Nothing is pushed while a merge, rebase, cherry-pick or revert is running: the app says what to finish or abort first.

## [0.7.0] - 2026-12-27

### Fixed
- **Some vaults said "Clean" while their changes were never saved.** It happened when a folder on the vault's ignore list is in the vault and is also hidden by its `.gitignore`: `.stfolder` or `.stversions` (Syncthing), or the whole `.obsidian` folder. The app then never reminded you and offered no commit. Your files were not touched, but edits you didn't commit some other way are in no commit and on no remote. **Did it hit you?** After the update, click the icon: an affected vault now shows its uncommitted files, and Commit & Push saves them. On an older version, run `git status` in the vault: notes listed there while the app says "Clean" mean yes. Vaults set to stage only files git already tracks were not affected.
- **Commit & Push during a merge conflict saved the `<<<<<<<` and `>>>>>>>` lines** in your notes, and pushed them. It now refuses while a file still has them, names the file and says what to do. It also refuses during a rebase. To look for old ones, run `git grep -n "^<<<<<<< "` in the vault.
- A vault git can't read or check (a locked file, for example) is no longer shown as clean: it shows git's reason.
- A failed commit or push now shows the real reason (nothing to commit, a hook's or the server's own words, a file git can't open), a hook that prints a lot no longer hangs the commit, and a message of only spaces uses your template.
- The menu and the icon name commits still to push beside changed files, and warn when a branch has no remote branch instead of saying "Clean".
- The example text in the feedback form's title field is light again.

### Added
- **A panel under the menu bar icon.** Click the icon: one line says whether everything is backed up, and each vault has a card with its uncommitted files, unpushed commits, last commit and push, and the buttons to deal with them. A failed commit or push is explained there in plain words.

### Changed
- The menu now opens with a right click or Control-click, with the commands it had.
- **A new look** for the reminder, the commit and snooze prompts, About and Welcome. "Pushed", "Committed", a failed push and the banner reminder are now the app's own small cards at the top right instead of macOS notifications and alerts, with buttons such as Push Again and Commit….
- Settings has a sidebar with General and Vaults, in the same look. The same settings as before, and the window now reopens on the page you left.

## [0.6.2] - 2026-12-25

### Fixed
- Maintenance release: small internal fixes, nothing changes in how you use the app.

## [0.6.1] - 2026-12-22

### Changed
- Usage data (when on) also says how the app was installed (Homebrew or download), Sparkle's update settings, launches and whether the last run quit normally, how often you open Settings, and whether each per-vault setting is the default or changed (never names, paths, messages or ignore patterns). README › Privacy lists every field.
- The daily usage report also says which of my other apps are installed on the same Mac (app names from a fixed list, nothing else), so I can see which apps are used together. The text under Settings → General → Usage Data says so too.
- The Ko-fi and feedback cards no longer appear while you are typing, holding a mouse button or using a menu.
- An open Ko-fi or feedback card closes when the Mac sleeps or locks, as if you chose "Ask me in 2 weeks" or "Not Now".
- The Ko-fi card closes after 2 minutes without input, as if you chose "Ask me in 2 weeks".

## [0.6.0] - 2026-12-12

### Added
- **Report a Bug…** and **Request a Feature…** in the menu: write it in the app and it becomes a GitHub issue, no GitHub account needed. You choose whether to include the app and Mac details (versions, how many vaults are set up and watched, launch at login, where git is installed) and the recent log, cut down to fixed phrases: never a vault name, path or remote URL.
- Now and then, after a vault is back in sync, a small card asks whether anything is broken or missing. "Don't Ask Again" stops it for good.
- Anonymous usage data, sent once a day (app and macOS version, which features are on, counts such as reminders shown). Turn it off in Settings → General → Usage Data. Details in the README.

### Changed
- The Ko-fi card and the feedback card never appear within 14 days of each other, and after you send a bug report the Ko-fi card waits until the next version or 30 days.
- Tipped on Ko-fi? Add your Ko-fi name to a feature request and it goes to the front of the queue.

## [0.5.3] - 2026-12-05

### Fixed
- The menu bar icon no longer has a hover tooltip. On macOS 27 a menu-bar tooltip could get stuck and show up later in the middle of the screen, away from the icon. VoiceOver still reads the icon's state.

## [0.5.2] - 2026-11-15

### Fixed
- No longer takes focus back from another app you clicked into right after opening a window.

## [0.5.1] - 2026-11-15

### Fixed
- On macOS 14 and later, Settings, About and the Welcome window opened from the menu bar come to the front and stay there, instead of opening behind the app you were using.
- The Commit… and Snooze… prompts from the menu come to the front.
- Check for Updates… brings the update window to the front.

## [0.5.0] - 2026-11-14

### Added
- Ko-fi support card: about 10 seconds after a vault the app reminded you about is back in sync (committed, and pushed when it pushes), a small receipt card may ask for a tip. It waits until 7 days after you install or update to this version, and until more than 15 reminders have been resolved. It asks at most 3 times a year, and never while a reminder, prompt or window of the app is open, while another vault still has uncommitted or unpushed changes, within an hour of a failed commit or push or after a conflict, when a vault needed more than one reminder, while you are away or while the microphone is in use. "Ask me in 2 weeks" snoozes it. "Nope, don't ask again" keeps it quiet until the next major version, and for at least 90 days. A card still open when a reminder, prompt or window of the app opens closes and counts as a snooze; so does a card left unanswered for 5 minutes while you are at the Mac. The card never takes keyboard focus, and the same three choices are in the status menu for keyboard and VoiceOver users. Hold ⌥ in the status menu for "Show Support Prompt Now" to preview it.

## [0.4.0] - 2026-11-04

### Added
- Updates from inside the app, with your permission. Obsidian Vault Git Watcher asks once, on its second launch, whether to check for updates automatically; with your yes it checks once a day (downloading the release feed from GitHub, which sends nothing about you) and asks before installing a new version. Check by hand with **Check for Updates…** in the About window or Settings › About. Updates are signed and need no `xattr` step. The status-icon menu has it too: **Check for Updates…**, or **Install Update X.Y.Z…** once one is found.

## [0.3.0] - 2026-10-30

### Added
- Welcome window on first launch (and after this update): what the app does, where its icon is, and the launch-at-login switch. Open it again from Settings > General > Welcome Guide….
- App menu with About, Settings…, Hide, Quit, Window and Help (online help opens the wiki) while a window is open.
- The status icon's VoiceOver label and tooltip name the vault that needs attention.

### Changed
- Settings, About and Welcome now show a Dock icon and the menu bar while open, so they can't get lost behind other apps.
- The reminder is titled "<vault> has uncommitted changes" and lists changes as "Modified: …", "New: …", "Deleted: …"; Hebrew and other non-ASCII file names show as written.
- Failure alerts say what failed ("Couldn't commit …", "Couldn't push …") and what to do next.
- The commit and snooze prompts have Commit and Snooze buttons and labeled fields.
- The status menu ends with "Quit Obsidian Vault Git Watcher".
- Settings > General is tall enough to show the About section without scrolling; minimize and zoom are dimmed.
- Uses the current macOS window-activation call, so the reminder no longer forces its way past the window you are typing in.

### Fixed
- Custom snooze rejects text, zero and negative hours instead of silently snoozing for 1 hour or firing at once.
- Status text and icon in the selected vault row stay readable on the selection color.

## [0.2.4] - 2026-10-25

### Changed
- Releases are now signed with a stable identity, so permissions survive future updates. After this one update you may need to re-allow any macOS permission prompts once.

## [0.2.3] - 2026-10-23

### Added
- About: request a feature / contribute. Two buttons open the feature request form and CONTRIBUTING.md; Ko-fi supporters' requests go to the front of the queue.

## [0.2.2] - 2026-10-23

### Fixed
- git is now found in Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`) before `/usr/bin/git`, so Intel Homebrew works. With no git installed the app shows a clear message instead of triggering macOS's command line tools install prompt. The LaunchAgent PATH includes `/usr/local/bin`.

## [0.2.1] - 2026-10-23

### Changed
- Universal build: now runs on Intel Macs (arm64 + x86_64).
- README polish: Requirements block, macOS 15+ first-launch steps, menu bar screenshot.

## [0.2.0] - 2026-10-19

First public release.

### Added
- Settings window (menu bar → Settings…, ⌘,): add vaults with a folder picker (git
  repository with a remote), remove, reorder, turn watching on or off, live status per vault.
- Per-vault settings: name, quiet period, daily reminder time and days, dialog or banner,
  snooze options, commit message template (`{date}` `{time}` `{files}` `{vault}`), stage
  all or tracked files only, ignored paths, push on/off with remote and branch, Obsidian
  vault name.
- General settings: launch at login, menu bar icon visibility and file count, log file,
  export and import of the config.
- Error states (folder missing, not a git repository, commits not pushed) and a Push item.
- About window and Support on Ko-fi menu items; new app and menu bar icons.
- Homebrew cask: `brew install --cask roypadina/tap/obsidian-vault-git-watcher`.

### Changed
- `config.json` has a schema version (2); version 1 files still load, and every change
  saves and applies live (no relaunch).
- No built-in vaults: the first launch opens Settings.
- Quit really quits; the LaunchAgent restarts the app only after a crash.

## [0.1.0] - 2026-09-26

### Added
- Menu bar app that reminds you to commit and push your vaults: quiet period, daily
  reminder, snooze, skip, commit & push from the dialog or the menu, several vaults from one
  `config.json`.
