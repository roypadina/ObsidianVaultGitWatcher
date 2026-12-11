# Security Policy

## Reporting a Vulnerability

Obsidian Vault Git Watcher runs `git` in the folders you add (stage, commit, push), so
security reports are taken seriously. Please **do not** open a public issue for security
problems.

Instead, use GitHub's private vulnerability reporting
(**Security → Report a vulnerability** on this repository).

You'll get an acknowledgement within a few days. Once a fix is available it will be released
and the report disclosed, with credit unless you prefer otherwise.

## Scope

Your vault contents and commits stay on your Mac. The app's network traffic is the `git push` you configure, to your
own remote, the once-a-day update check if you allow it when asked (it downloads the
release feed from GitHub and sends nothing about you), one anonymous usage report a day that you can turn off
(Settings → General → Usage Data; fields listed in the README's Privacy section), and a bug report or feature
request when you send one. Relevant areas: the Sparkle update path, the feedback relay client (`FeedbackKit.swift`,
`UsageData.swift`; what a report may hold, and that the log is cut down to fixed phrases),
how `config.json` values reach `git` (remote and branch names are validated so they can't be
read as options), what the commit action stages, and the LaunchAgent it installs for launch at
login.
