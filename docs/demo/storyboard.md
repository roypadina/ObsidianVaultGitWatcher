# Obsidian Vault Git Watcher demo — storyboard (12.8 s, loops)

Why it is worth installing: notes edited in Obsidian sit uncommitted for days; the app waits until you stop editing, then reminds you
with the changed files in plain words and commits + pushes in one click. The panel and the
reminder are the app's real views, drawn offscreen by `shots.swift`; the menu bar glyph is its real `menubar@2x.png`. Fake data: vaults "Notes" (3 changes) and "Journal" (clean), README demo names; commit message "Weekly review".

| # | Scene | Start | Dur | What happens | Caption |
|---|-------|-------|-----|--------------|---------|
| 1 | icon | 0.0 | 2.0 | Menu bar, clock 10:41. Calm diamond glyph; at 0.6 s the badge dot appears (a vault now has uncommitted changes). | A dot appears when a vault has uncommitted changes |
| 2 | panel | 2.0 | 3.4 | Cursor to the icon, click: item highlights, the panel opens at once (1 of 2 not backed up; Notes with 3 uncommitted files, Journal clean). The pointer rests on Notes. Click on the desktop: it closes. | One click shows what isn't backed up yet |
| 3 | reminder | 5.4 | 2.2 | Clock 11:42 (an hour of quiet later). The reminder dialog appears at once, centred: "Notes has uncommitted changes", Modified/New lines, commit message field, Snooze for: 1 hour, Commit / Snooze / Skip these changes. | After you stop editing, a reminder lists the changes |
| 4 | commit | 7.6 | 3.0 | The message is typed ("Weekly review"), cursor glides to Commit, click: dialog closes at once; 0.4 s later the badge is gone. | Type a message, click Commit, and it's pushed |
| 5 | clean | 10.6 | 2.2 | Calm glyph. Cursor to the icon, click: the panel now says "Everything is backed up". | Everything is backed up, until you edit again |

Transitions: 0.2 s crossfade between scenes; captions fade old 0–0.12 s / new 0.12–0.35 s; the last 0.2 s dissolves into scene 1's first
frame (calm icon, closed bar: clean loop). Cursor: system arrow, eased glides, click = dip + ripple; visible only while it points at something.
Not shown: the "Backed up" card after the commit.
Render: `./render.sh` (swiftc + 30 fps frames + encode).
