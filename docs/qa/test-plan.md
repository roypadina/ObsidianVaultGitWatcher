> Runner: Scripts/qa.sh fast|full. Plan IDs ↔ tests are checked strictly (a test ID not in the plan, or a
> plan ID with no test and not DEFERRED, fails the run).
> Release gate: qa.sh full green, every P0 GUARD passes, every open P0 XFAIL named in the release notes.

# ObsidianVaultGitWatcher: panel, menu, commit and push QA test plan

- Baseline: v0.6.2 plus the unreleased panel. Evidence: code read of Core.swift, Panel.swift, AppDelegate.swift, Commands.swift, Dialogs.swift, Notices.swift. No field data was collected, so there is no XFAIL-C; P0 = core-promise GUARDs and the most credible XFAIL-S.
- Not covered here: Settings, pictures, scheduling rules, config, feedback, support card, usage data, updates.

## 0. How to read

| Status | Meaning |
|---|---|
| GUARD | works today, must stay |
| XFAIL-S | suspected from the code, expected to fail; the first run confirms |

Layers: `unit` = pure call; `it` = the app code against throwaway git repositories. Nothing here is on screen.

"Card" = one vault's block in the panel. "Refresh" = read `currentStatus(vault)`, then drop a stored failure whose `isOver` is true (what `show` does).

## 1. Model

- Actors: the user (panel buttons, ⋯ menu, right-click menu, notice buttons, a terminal), Obsidian (writes files at any time), the app's git processes, the remote.
- State: the git repository and its remote (written by the app, the user, Obsidian); per-vault state file (`due`, `skipped`; written by snooze, skip, commit, the scheduled check); in memory `store.statuses`, `store.failures` (written on a failed commit or push, cleared at refresh), `store.busy` (written while git runs).
- Redirection: the state file and config follow `OBSIDIAN_VAULT_GIT_WATCHER_CONFIG`. `UserDefaults.standard` (usage counts, support card) needs `CFFIXED_USER_HOME`. The general pasteboard cannot be redirected today (harness 4).
- Invariants:
  1. What the card, the menu title and the icon say is true and agrees.
  2. One press = one action, on that vault only.
  3. A failed or refused commit or push loses nothing, and its reason is git's real reason.
  4. Never a force push; conflict markers never reach the remote.

## 2. Scenario catalogue

### 2.0 Already covered (do not duplicate)

The app's `--selftest` (Scheduler.swift `selftest`, Panel.swift `panelSelftest`): roles and header sentence from hand-made statuses, `isOver` for a push failure, `plainGitError` on fixed strings, menu titles and order, snooze menu, snooze and skip per vault, commit and push to the upstream and to a configured remote/branch, missing-remote push error, unpushed count, scheduling rules, config.

### S — Vault state

What the card, the menu and the icon say about a vault.

#### S-01 | P0 | it | GUARD | Each vault state reads true on its card and header
- Given: throwaway vaults with local bare remotes: clean; 2 uncommitted files; 1 unpushed commit; snoozed; skipped; folder removed; no commit yet; behind (another clone pushed, then fetched); diverged (behind plus 1 local commit).
- When: each is refreshed and the panel is rendered off screen, one vault alone and then two together (clean + 2 files).
- Then: card texts name the state ("Clean", "2 uncommitted files", "1 commit to push", "Snoozed until", "skipped until something changes", "Folder not found", "No commits yet"); behind reads Clean, diverged "1 commit to push".
- And: the card's buttons match the state; with two vaults the header says "1 of 2 not backed up", with only clean ones "Everything is backed up".
- Discriminates: nine different repository shapes plus a two-vault list — a mixed-up state, count or card shows the wrong words.
- Evidence: Core.swift `classify`, `currentStatus`; Panel.swift `VaultLook`, `VaultCard.buttons`.

#### S-02 | P0 | it | GUARD | A vault git cannot read is never shown as clean or backed up
- Given: a vault with a new file that has mode 000, so `git add` fails.
- When: it is refreshed.
- Then: the state is not "clean", the card does not say Clean and the header does not say "backed up".
- Was: `fingerprint` returned nil on any git error and nil meant clean; the status now asks `pendingTree`, which throws, and shows git's reason.
- Evidence: Core.swift `pendingTree`, `classify`.

#### S-03 | P0 | it | GUARD | The menu title and the menu bar icon say what the card says
- Given: (a) a clean vault with push on and no upstream; (b) a vault with 2 uncommitted files and 1 unpushed commit.
- When: card, menu and icon state are built from the same refresh.
- Then: (a) the menu title is not "Clean" and the icon state is not "clean"; (b) the menu title names both the 2 files and the 1 commit.
- And: a snoozed and a skipped vault name the commit too; a clean vault on a detached HEAD reads "Detached HEAD" and its icon state is "error".
- Was: (a) title "Clean" and icon "all vaults clean" while the card said nothing is pushed, (b) the title named only the files; `statusText` and `iconState` now follow the card.
- Discriminates: a vault with no upstream, and one with files and commits at once.
- Evidence: Core.swift `statusText`; AppDelegate.swift `show` (icon state).
- HARNESS: icon state as a static function (harness 5).

#### S-04 | P1 | it | GUARD | A merge, a rebase or a detached head is named as such
- Given: three vaults: a merge with a conflict; a rebase stopped on a conflict; a detached HEAD with a clean tree.
- When: each is refreshed and its card and menu title are read.
- Then: the card or title says "merge", "rebase" and "detached" respectively; the detached one does not say "This branch has no remote branch".
- Was: the first two read "N uncommitted files", the third a missing remote branch; the card now names the unfinished operation or the detached HEAD and says what to do.
- Evidence: Core.swift `classify`, `currentStatus` (`noRemoteBranch`); Panel.swift `VaultLook`.

### A — Buttons and actions

What a press does, when it is offered, and what is said after it.

#### A-01 | P0 | it | GUARD | Every panel button, menu item and notice button does its one action on its own vault, once
- Given: two vaults, Alpha and Beta, both with changes and 1 unpushed commit; a recording app object; a private pasteboard.
- When: Beta's card buttons are pressed (Commit & Push…, Push 1 Commit, Skip, Open in Obsidian, then with a failure Push Again, Copy Details, Vault Settings…); each item of Beta's ⋯ menu and snooze menu is invoked (Custom… excluded: modal); each notice button is run (Push Again, Commit Again, Copy Details, Vault Settings…).
- Then: each makes exactly 1 call or effect for Beta; Alpha's repository, remote and state file are unchanged; Commit Again reuses the same message; two quick presses of Push give 1 push at the remote.
- Discriminates: two vaults and a remote hook that counts pushes — a wrong vault or a double run shows.
- Evidence: Panel.swift `VaultCard.buttons`; AppDelegate.swift `vaultMenu`, `snoozeMenu`, `run`; Notices.swift `Notices.notice`.

#### A-02 | P1 | it | GUARD | The menu offers only what the card offers
- Given: (a) a vault with changes while `store.busy` holds "Pushing…"; (b) a skipped vault.
- When: the card is rendered and `vaultMenu` is built.
- Then: (a) no enabled Commit, Push, Snooze or Skip item (the card has no such button); (b) no Snooze or Skip item. Open folder, Open in Obsidian and Vault Settings stay.
- And: Skip and Snooze chosen from a menu opened before git started write nothing while it is busy.
- Was: all were offered while busy and a message typed there was dropped; the menu now shows the busy words instead.
- Evidence: AppDelegate.swift `vaultMenu`, `run`, `skip`; Commands.swift `cliCommit`; Panel.swift `VaultCard` (`busy`, `s.state != "skipped"`).

#### A-03 | P0 | it | GUARD | A failure stays exactly as long as its problem and never hides a newer one
- Given: (a) a push to a not yet existing remote branch, refused by the remote; (b) a commit refused by a hook, the files then committed in a terminal, not pushed; (c) a refused commit, then a successful retry, then a new edit; (d) a failed push, then the vault folder is removed.
- When: each vault is refreshed and its card is read.
- Then: (a) the failure is still on the card; (b) and (c) no "commit failed" reason remains; (d) the card says "Folder not found" and offers Vault Settings…, not Push Again.
- Was: (a) an unknown unpushed count read 0 and dropped it, (b) state "error" kept it, (c) nothing cleared it on success, (d) the old failure text replaced the problem; `isOver` and the success path now tie it to its problem.
- Discriminates: the remote branch, unpushed count, new edit and missing folder each set one case apart.
- Evidence: Core.swift `VaultFailure.isOver`; Panel.swift `VaultLook.init` (`if let failure`); SupportPrompt.swift `noteGitFailure`.

#### A-04 | P1 | it | GUARD | A notice's Push Again and Commit Again act with the vault's current settings
- Given: a vault with an unpushed commit, and its "push failed" and "commit failed" notices.
- When: in Settings the branch changes, then push is switched off, then the vault is switched off, then removed; the notice buttons are pressed after each.
- Then: the push goes to the new branch only; with push off the commit is not pushed; a switched-off or removed vault is not touched.
- Was: the notice held the vault as it was when the notice was made; `run` now looks it up by id.
- Evidence: AppDelegate.swift `run`; Notices.swift `Notices.notice`.

#### A-05 | P1 | it | GUARD | Copy for Agent gives the selected vault's event and preserves its state
- Given: a clean vault, a vault with a changed note, a failure notice, a banner reminder, a reminder dialog and a private pasteboard.
- When: Copy for Agent is picked from the vault menus and pressed in a failure, banner or dialog.
- Then: the copy has the selected vault, the reason or changed-file count, and read-only Git commands for its literal folder. The repository, index, scheduled reminder and dialog text remain as they were. Clean and busy vaults have no copy item.
- Evidence: CopyForAgent.swift, AppDelegate.swift, Dialogs.swift, Notices.swift.

### G — Commit and push

The git work itself: nothing lost, nothing forced, true reasons.

#### G-01 | P0 | it | GUARD | Commit and push lose nothing and never force
- Given: a vault and its bare remote; a pre-commit hook that refuses once; a second clone that pushes to the same branch.
- When: commit is refused, retried with the hook gone, then the other clone pushes and the vault commits and pushes again.
- Then: after the refusal the files are unchanged on disk and still reported; the retry lands the message locally and on the remote; the diverged push is refused with "Pull them first", the remote tip stays the other clone's, the local commit is kept, and `pushArgs` holds no `--force`, `-f` or `+` refspec.
- Discriminates: a second clone moves the remote — a forced push would replace its tip.
- Evidence: Dialogs.swift `commitVault`, `pushArgs`, `commitAndPush`.

#### G-02 | P0 | it | GUARD | The reason shown is git's real reason
- Given: (a) a clean vault; (b) a pre-commit hook printing `QA-HOOK-REASON` and refusing, commit message "notes: timed out"; (c) a remote pre-receive hook printing `QA-SERVER-REASON` and refusing.
- When: commit (a, b) or push (c) fails.
- Then: (a) "There is nothing to commit."; (b) names `QA-HOOK-REASON`, not "can't be reached"; (c) names the remote's refusal (the hook's line, or "declined"), not only "failed to push some refs".
- And: (d) a refusing pre-push hook, (e) a mode 000 file and (f) a pre-commit hook saying "timed out" show their own reason, never "refused the sign-in".
- Was: (a) only the command line, (b) words of the commit message matched as the error, (c) the last stderr line; git's stdout is now read too, the message is left out of the command and the remote's words are shown.
- Evidence: Core.swift `git` (stderr only, args in the message), `plainGitError`.

#### G-03 | P1 | it | GUARD | A hook that prints a lot does not hang the commit
- Given: a pre-commit hook writing 200,000 bytes to stderr and exiting 0. If nobody reads them it gives up after 10 s, also with exit 0 (perl: unblock SIGALRM, which arrives blocked from the app's GCD thread, and `_exit(0)` on it): after a killed hook git writes its own error into the same full pipe and hangs for ever.
- When: the vault commits and pushes.
- Then: it succeeds in under 5 s and the commit is on the remote.
- And: a hook that leaves a background job running (`sleep 8 &`) does not make the commit wait for it.
- Was: git's stdout was read to the end first and the full stderr pipe blocked the hook; stderr now goes to a temporary file.
- Evidence: Core.swift `git` (read order).

#### G-04 | P0 | it | GUARD | Unresolved conflict markers are never committed or pushed
- Given: (a) a vault with a conflicted merge; (b) one with a rebase stopped on a conflict.
- When: Commit & Push runs.
- Then: the remote tip is unchanged, no commit holds `<<<<<<<`, and the conflict is still there to resolve.
- Was: `git add -A` staged the markers and pushed them; `commitVault` now refuses before it stages anything, also for the reminder's Commit.
- Evidence: Dialogs.swift `commitVault`; Core.swift `addArgs`.
- And: the refusal names the file (merge) or the rebase, and says what to do; index, HEAD, remote tip and file bytes stay.

#### G-04b | P0 | it | GUARD | A merge resolved by hand commits and finishes
- Given: a merge conflict resolved in the file, not yet `git add`ed.
- When: Commit & Push runs.
- Then: a merge commit lands and is pushed, the merge is over.
- Discriminates: a guard that refuses on any unmerged file fails it.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04c | P1 | it | GUARD | A binary conflict commits as before
- Given: a merge conflict in a binary file (no markers).
- When: Commit & Push runs.
- Then: this Mac's version is committed as the merge and pushed (pinned behaviour).
- Discriminates: a guard that refuses on any unmerged file fails it.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04d | P1 | it | GUARD | A changed-here, deleted-there conflict keeps the file
- Given: a file changed here and deleted on the merged branch.
- When: Commit & Push runs.
- Then: the merge is committed with the file kept.
- Discriminates: a guard that refuses on any unmerged file fails it.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04e | P0 | it | GUARD | Cherry-pick and revert conflicts with markers are refused
- Given: a stopped cherry-pick and a stopped revert, in a file named `timed out.md`.
- When: Commit & Push runs.
- Then: refused with the file named, nothing changed, the status names the operation.
- Discriminates: the file name would read as a network error if the refusal went through the keyword match.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04f | P0 | it | GUARD | A linked worktree vault is guarded too
- Given: a vault that is a linked worktree (`.git` is a file), with a merge conflict, then a rebase conflict.
- When: Commit & Push runs, then again after abort with a new note.
- Then: both refused with nothing changed; the normal commit is pushed.
- Discriminates: a mark looked up under `<vault>/.git/` is missed there.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04g | P1 | it | GUARD | A failing check command refuses and shows git's reason
- Given: a git that fails only `ls-files -u`, or only `rev-parse --git-path`.
- When: Commit & Push runs.
- Then: refused with that reason, nothing changed.
- Discriminates: ignoring the check error would commit.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-04h | P0 | it | GUARD | Only unresolved markers block a commit
- Given: a note that quotes conflict markers; then two conflicted files beside it; a detached HEAD.
- When: Commit & Push runs.
- Then: the note commits; the refusal names the first conflicted file "and 1 more", not the note; on a detached HEAD the commit lands.
- Discriminates: searching every changed file, or refusing on detached, fails it.
- Evidence: Dialogs.swift `refuseUnfinished`; Core.swift `unfinishedOperation`.

#### G-06 | P0 | it | GUARD | An ignore entry that `.gitignore` also covers does not stop the add, and excludes exactly what it did
- Given: a tree with tracked, changed, deleted and new files, submodules and nested repositories; ignore lists with the defaults, wildcards, `**`, a space, brackets, trailing slashes, nested and non-ASCII names.
- When: each list is staged (all, and tracked only) and listed by status, with the old arguments in a tree without the `.gitignore` line, with today's arguments with the line, and with today's arguments without it.
- Then: `git add` succeeds and the three lists are identical (with the line: minus what `.gitignore` itself hides); a vault set up like Syncthing's reads pending and Commit & Push lands.
- Was: every entry was passed as `:(exclude,glob)entry`, whose literal start made `git add` fail: the vault read "Clean" and Commit & Push failed. `excludePatterns` leaves no literal start.
- And: one accepted difference is pinned: a folder entry with a parent (`deep/sub/`) naming a submodule whose folder was deleted now stages the removal (the old arguments left it out).
- Discriminates: with the old `pathspec` the `.gitignore` cases fail.
- Evidence: Core.swift `excludePatterns`.

#### G-07 | P0 | it | GUARD | A state check that fails never reads as clean or backed up
- Given: a clean, fully pushed vault, and a git that fails one of the status commands at a time, each with its own reason.
- When: it is refreshed and the card, header, menu title and icon state are read.
- Then: "Couldn't check this vault." with git's reason on card and menu, icon "error", header not backed up; an earlier failure is kept. No upstream, a detached HEAD, a gone upstream and a folder that is no repository keep their old answers.
- Was: a failed `rev-list` read as 0 unpushed commits ("Clean", backed up), a failed `rev-parse` as "Not a git repository" or "No commits yet", and others were swallowed.
- Discriminates: each command fails alone, so one swallowed error shows.
- Evidence: Core.swift `classify`, `gitAsk`, `commitsAhead`.

#### G-05 | P2 | it | GUARD | A message of only spaces uses the vault's template
- Given: a vault with a change.
- When: it commits with the message "   ".
- Then: the commit lands with the template message.
- Was: passed to git as is, which aborted; `commitVault` now treats a message of only spaces as empty.
- Evidence: AppDelegate.swift `commit(_:)`; Dialogs.swift `commitVault` (`msg.isEmpty`), `askMain` (trim).

#### G-08 | P0 | it | GUARD | A push that stops moving is stopped, a slow one is not
- Given: (a) a server that takes the objects and never answers; (b) the same during Commit & Push; (c) an upload slowed to about three times the limit; (d) a server that keeps printing for longer than the limit; (e) a server that refuses after git printed progress.
- When: each is pushed with a 2 s limit on time without progress.
- Then: (a, b) the push ends with "no progress", no process or lock is left (git itself leaves its temporary incoming folder on the server after any signal), the commits stay unpushed, Push Again works; (c, d) the push succeeds; (e) the reason is the server's, without progress lines.
- Was: a push had no limit; the card showed "Pushing…" for ever.
- Discriminates: a silent server against a slow but moving one.
- Evidence: Dialogs.swift `pushVault`; Core.swift `git` (`stallLimit`).

#### G-08b | P0 | it | GUARD | Commit & Push keeps the commit when the push sticks
- Given: as G-08.
- Then: the commit is there, unpushed, nothing left to commit, no lock.

#### G-08c | P0 | it | GUARD | A slow upload that keeps moving succeeds
- Given: as G-08.
- Then: it lands, though it takes over twice the limit.

#### G-08d | P0 | it | GUARD | A server that keeps printing is not cut off
- Given: as G-08.
- Then: it lands.

#### G-08e | P0 | it | GUARD | Progress lines are not the reason
- Given: as G-08.
- Then: the refusal is the server's own words.

#### G-09 | P0 | it | GUARD | Nothing is pushed while a merge, rebase, cherry-pick or revert is running
- Given: a vault that pushes to origin/main by name, with an unpushed commit and each operation stopped on a conflict; a cherry-pick of two commits resolved through Commit & Push; a failing check command.
- When: the card's button, the menu item, the notice's Push Again and Commit & Push run.
- Then: the remote, HEAD, index and files are unchanged, the message says what to do, and after `--abort` the old refusal is gone and a plain push works.
- Was: a rebase pushed its half-replayed history.
- Discriminates: pushing by name is accepted by git from a detached HEAD, so only the app's check stops it.
- Evidence: Dialogs.swift `pushVault`; Core.swift `unfinishedOperation`.

#### G-09b | P0 | it | GUARD | A cherry-pick still running after a commit is not pushed
- Given: as G-09.
- Then: the commit lands, the remote does not move.

#### G-09c | P0 | it | GUARD | A failing check refuses the push
- Given: as G-09.
- Then: the remote does not move and git's reason is shown.

### H — Notification History

#### H-01 | P0 | it | GUARD | The timeline records each popup and dialog outcome
- A table covers shown, panel, suppressed, replaced, closed, timed out, gone, clean, off, snooze and every action. A replacement has its own shown step.

#### H-02 | P0 | it | GUARD | A popup snooze keeps the same entry through a wake
- The returning popup keeps its ID. Clearing drops subsequent steps for the deleted row and a real return starts an entry again.

#### H-03 | P0 | it | GUARD | History acts only on the matching vault and current work
- Check every kind, a busy or removed vault, a different folder, cleared and newer failures, and changed, clean or skipped trees. The kit asks for the action again by ID.

#### H-04 | P0 | it | GUARD | A snoozed dialog survives a restart
- Reload the stored UUID from a real vault state file. The next banner uses the same ID. A clean vault resolves the entry and clears the metadata.

#### H-05 | P0 | it | GUARD | CLI actions keep compatible state and write no history
- Run status, both snoozes, skip and commit in a throwaway vault. The optional string keys stay compatible with the scheduler and no history or lock file appears.

#### H-06 | P1 | it | GUARD | Retention settings and launch maintenance
- Invalid retention defaults to seven days. Valid values round trip. Launch trims old entries and interrupts only earlier open notices that would otherwise stay open.

#### H-07 | P0 | it | GUARD | No Git details or paths reach the history file
- Set the same marker in the commit message, file, folder, remote, branch and actual Git error. Check the JSONL contents and mode.

#### H-08 | P1 | it | GUARD | Clear is global and deleting a vault keeps its entries
- Change the selected vault by removing it. Its history stays with no live buttons, Clear still removes both vaults' history, and all three menus offer ⌘Y.

#### H-09 | P1 | it | GUARD | Update events stay with the offered version
- The update entry records shown, Later, shown again, closed and What’s New. Only the version still offered has a What’s New button.

#### H-10 | P0 | it | GUARD | History stays with its folder and push target, and out of the vaults
- Another remote or another folder behind the same state file gives another reference. With the config folder inside a watched vault, or another app file of that name, nothing is written to disk.

## 3. Harness

Rules for every test:
- Never read, list, fetch or touch a real Obsidian vault, the real config folder or the installed app. Only throwaway repositories with local bare remotes under the sandbox; invented vault names.
- No network git, no real credentials: `HOME` and `CFFIXED_USER_HOME` in the sandbox, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_TERMINAL_PROMPT=0`, `OBSIDIAN_VAULT_GIT_WATCHER_CONFIG` in the sandbox, set before the global `store` is first used. Each repo sets its own `user.name`, `user.email`, `commit.gpgsign=false`.
- Offscreen only: no window ordered front, no popover, no `runModal` (never `commit(v)` without a message or `snoozeCustom` un-overridden), no status item (`statusItem`, `show` create one), no notification, sound, `NSWorkspace.open`, LaunchAgent or updater. Never press a `PDMenuButton` (it opens a menu): call `vaultMenu` / `snoozeMenu` and send the item's action.
- Every test run has a 2-minute limit (`perl -e 'alarm 120; exec @ARGV' …`; build first, then run). The self-test runs only from a copy of the built app with another bundle id and a throwaway HOME and config.

To build, smallest first:
1. `qa/Package.swift`: library of `App/*.swift` except `main.swift` (symlinks), Swift 5 mode; PadinaDesignSystem by path `../build/PadinaDesignSystem-0.2.0`; Sparkle by `-F ../build/sparkle-2.10.1` with an rpath. Stub anything `main.swift` alone defines, if the build asks. `QACase.swift`, `Scripts/qa.sh` with the environment above (`swift build --build-tests`, then `swift test --skip-build`); its compile-only app build is `OBSIDIANVAULTGITWATCHER_SIGN_IDENTITY=- ./build.sh`.
2. Vault factory: repo + bare remote + optional hooks (client and remote) + second clone; adds the vault to `store`, clears `statuses`, `failures`, `busy` per test.
3. Recording `AppDelegate` subclass: `refreshDisplay` does nothing; `commit(_:)`, `showInObsidian`, `showFolder`, `openSettings`, `vaultSettings` record only; `commit(_:_:)`, `push`, `skip` record and call `super`; set as `NSApp.delegate`; a wait until `store.busy` is empty. Panel helper: host `PanelView` off screen, read its texts, press its buttons through the accessibility tree (`AXEnhancedUserInterface` set in the test process).
4. App change, behaviour unchanged: `copyText` writes to an injectable pasteboard (default the general one), so a test never touches the user's clipboard.
5. App change, behaviour unchanged: the icon state line in `show` becomes a static function of the statuses (S-03).

## 4. Product decisions

| PD | Question | Options | Recommended default (tests assert this) | Scenarios |
|----|----------|---------|------------------------------------------|-----------|
| PD-1 | What should Commit & Push do while a merge or rebase has conflicts? | A (today): commit everything and push / B: refuse and say "resolve first" / C: ask first | Answered B for unresolved markers and rebase (owner, 2026-12-27) | G-04, S-04 |

## 5. Batches

| Batch | IDs | Files | Harness |
|---|---|---|---|
| B1 | S-01, A-01, G-01 first (they prove the harness), then S-02, S-03, S-04, A-02, A-03, G-02, G-03, G-04, G-05 | `qa/`, `Scripts/qa.sh`, `App/Notices.swift` (pasteboard), `App/AppDelegate.swift` (icon state) | 1–5 |
