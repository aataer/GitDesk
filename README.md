# GitDesk

[![CI](https://github.com/aataer/GitDesk/actions/workflows/ci.yml/badge.svg)](https://github.com/aataer/GitDesk/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A friendly, native Git client for macOS (SwiftUI + AppKit), inspired by Git Extensions.
English and Turkish.

**Download:** the latest signed and notarized build is on the
[Releases page](https://github.com/aataer/GitDesk/releases/latest); it updates itself.

## Requirements

- macOS 15 or later, Xcode 26 / Swift 6.2+
- Git: Homebrew git (`/opt/homebrew/bin/git`) is preferred; otherwise Apple's `/usr/bin/git`.
  A different one can be picked in Settings.

## Build and run

**Xcode:** open `GitDesk.xcodeproj` and run the **GitDesk App** scheme. (The plain "GitDesk" scheme is
the Swift package's executable; it builds but has no icon or localizations.)

**Command line:**

```sh
swift test                               # GitCore + app-model tests (real git, throwaway repos)
scripts/bundle.sh release --open         # builds build/GitDesk.app without Xcode and opens it
open -a build/GitDesk.app ~/src/my-repo  # open a repository directly
```

## Features

**Repositories** — open, clone (with progress), create; recent repositories; drop a folder on the window
or the Dock icon; `open -a GitDesk <folder>`. One window per repository: opening it again (or a
subfolder of it) brings the existing window forward.

**Changes** — staged / unstaged / conflicted files. Stage or unstage whole files (button, Space,
double-click, context menu), single **hunks**, or **individual lines** (click line numbers, Shift-click
for a range). Discard files, hunks or lines; discarded new files go to the Trash. Stash changes.

**Diff viewer** — unified or **side-by-side**, with **word-level highlighting** of what changed inside
a line, line numbers, CRLF-safe, binary/empty detection.

**Commit** — summary + description, amend, plain-language hints when Commit is disabled.
**✨ Suggested messages**: a click writes a message from the staged changes, with Apple's on-device
model (macOS 26 with Apple Intelligence; nothing leaves the Mac) or, if you choose, Claude with your own
Anthropic API key (Settings ▸ AI). Off unless one of them is available and chosen; never runs on its own.

**History** — commit **graph** (lanes for every branch, or just the current one), branch/tag badges,
infinite scrolling, commit details and per-file diffs. Browse any branch or tag from the sidebar.

**Branches & tags** — switch (toolbar menu, double-click), create with live name validation, delete,
check out remote branches. **Drag a branch onto the current branch** to merge or rebase. Create
(lightweight or annotated), push and delete tags.

**Merge, rebase, cherry-pick, revert** — from context menus; a banner shows what's in progress with
Continue / Abort / Skip. **Conflict editor**: pick ours / theirs / both per conflict, explained in plain
words (including what "ours" means during a rebase), or keep one side for the whole file.

**Stashes** — list, inspect files and diffs, apply, apply-and-delete, delete.

**Edit History (interactive rebase)** — right-click a commit ▸ *Edit History from Here…*: drag to
reorder, and keep, reword, squash, fix up or drop each commit. Works **across merges** too
(`--rebase-merges`): merges are kept, and squash/fixup only joins a commit with its own parent. Warns
when commits are already pushed; undoable with ⌘Z.

**Worktrees and submodules** — the sidebar lists both. *Check Out in New Worktree…* on any branch puts
it in its own folder and opens it in a new window; remove or prune worktrees. Submodules show whether
they are downloaded and at the recorded commit; download / update them, or open one in its own window.

**Blame and file history** — right-click a file ▸ *Blame and History*: who changed each line (with an
age bar and uncommitted lines marked), "show the file before this change", and every commit that
touched the file, following renames.

**GitHub, GitLab, Bitbucket & Azure DevOps** — when origin is on GitHub (incl. Enterprise), GitLab
(incl. self-hosted), Bitbucket Cloud or Azure DevOps: list open pull / merge requests and **review them
in the app** — CI checks, the conversation (comments, line comments, approvals), the changed files with
diffs (fetched from origin), and **comment, approve or request changes**. Check one out (GitHub/GitLab
forks too, without overwriting local work), create one for the current branch, and "Open on …" for
commits and branches. **CI status** also shows in each commit's details in History. Tokens live where
git keeps its HTTPS credentials (osxkeychain → Keychain): add one in Settings ▸ Accounts, or GitDesk
uses the one git already has. Public repositories work without a token.

**Undo (⌘Z)** — commit, amend, merge, rebase, cherry-pick, revert, pull, branch/tag/stash deletion and
more can be undone from the Edit menu or the toast that appears after the action. Undo refuses if the
branch moved since (so newer work is never thrown away).

**Remotes** — fetch, pull (fast-forward by default), push, **Publish Branch**; live progress
("Receiving objects 45%") and cancel. **Sign-in prompts**: when git or ssh needs a password, token,
passphrase or host confirmation, GitDesk shows a native dialog (via `GIT_ASKPASS` / `SSH_ASKPASS`);
macOS Keychain remembers it through git's osxkeychain helper.

**Errors with one-click fixes** — e.g. "The remote has new commits" → Pull with Rebase / Merge;
"You have uncommitted changes" → Stash Changes and Switch.

**Auto-updates** — Sparkle, enabled once a feed and signing key are configured (see Releasing).

**Also** — Git Console (every command the app runs), Settings (git executable, clone folder, your git
name/email, accounts, updates, diff layout, AI), English and **Turkish**, live refresh via FSEvents, menu commands and
keyboard shortcuts for everything.

## Architecture

```
Sources/GitCore            Library, no UI. Runs the git CLI (like Git Extensions) and parses its output.
  Process/                 GitRunner (async Process, cancellation, progress, env), errors, GitFailure,
                           GitLocator, GitGlobalConfig
  Parsers/                 status --porcelain=2, log, for-each-ref, diff (+ word diff, split rows),
                           name-status, conflict markers, stash list, tags, progress
  Graph/                   CommitGraphLayout — incremental lane layout for the history graph
  Hosting/                 GitHub/GitLab/Bitbucket/Azure DevOps: remote URL parsing, REST client
                           (pull requests, CI status, reviews), tokens via git credentials
  Models/                  Commit, Branch, FileChange, FileDiff, Stash, Tag, InProgressOperation…
  Repository.swift         Every git operation, each `@concurrent` (never on the main actor)
  Repository+StashTagsUndo.swift, Repository+History.swift (blame, file history, PR checkout),
  Repository+InteractiveRebase.swift (incl. --rebase-merges), Repository+SubmodulesWorktrees.swift,
  Repository+CommitSummary.swift
  Watching/                FSEvents → AsyncStream<RepositoryChange>
Sources/GitDesk            The app (MainActor by default).
  App/                     App, commands, main.swift (also the askpass entry point), AskPass
  AI/                      Commit message suggestions (FoundationModels on-device, Claude API), API key store
  Models/                  RepositoryModel (+Undo, +StashesTags, +Hosting, +AI…), HistoryModel,
                           PullRequestsModel, ConsoleModel, SettingsModel, UserFacingError, UndoEntry…
  Views/                   Welcome, Main, Changes, Diff, History, Stashes, Branches, Console, Settings
Support/                   Info.plist, GitDesk.xcconfig (bundle id + version), AppIcon.icns,
                           Resources/ (Assets.xcassets, Localizable.xcstrings)
Tests/GitCoreTests         Swift Testing: parsers + integration tests against real throwaway repositories
Tests/GitDeskTests         App-model tests (undo) and askpass prompt handling
```

Engineering rules follow the `macos-swiftui-appkit` skill (Swift 6 strict concurrency, `@Observable`,
no work in `body`, menu commands for every action, accessibility labels, system colors).

## Scripts

| Script | What it does |
|---|---|
| `scripts/bundle.sh [debug\|release] [--open]` | Builds `build/GitDesk.app` from the Swift package (icon, localizations, ad-hoc signed). |
| `scripts/release.sh` | Archive → Developer ID export → notarize → staple → signed, notarized DMG (+ Sparkle appcast). See setup below. |
| `scripts/sparkle-setup.sh <feed-url>` | One-time auto-update setup: creates the EdDSA signing key in your Keychain and writes the public key + feed URL into `Support/GitDesk.xcconfig`. |
| `scripts/update-strings.sh` | Extracts every localizable string into `Support/Resources/Localizable.xcstrings`. New strings show up untranslated; translate them in Xcode's String Catalog editor. |
| `scripts/make-icon.sh` | Re-renders the app icon (`scripts/make-icon.swift`) into the `.icns` and the asset catalog. |
| `scripts/snapshot.sh <repo> <out.png> [section] [file]` | Debug builds: writes a PNG of the window, so the UI can be checked from scripts without Screen Recording permission. Sidebar/toolbar materials and the welcome screen render blank (an AppKit capture limitation). |

## Releasing (outside the Mac App Store)

GitDesk runs `git` on arbitrary folders, which the App Store sandbox doesn't allow, so it ships as a
Developer ID–signed, notarized download. One-time setup:

1. Create a **Developer ID Application** certificate (Xcode ▸ Settings ▸ Accounts ▸ Manage
   Certificates; only the team's Account Holder can create it).
2. Put your team ID in `Support/GitDesk.xcconfig` (`DEVELOPMENT_TEAM = …`).
   If Xcode says *"This operation can only be performed by the Account Holder"*, you're in a team
   where someone else is the Account Holder: create a CSR on your Mac (Keychain Access ▸ Certificate
   Assistant ▸ Request a Certificate From a Certificate Authority), and have the Account Holder create
   the Developer ID Application certificate from it on developer.apple.com. Your private key never
   leaves your Mac.
3. Store notary credentials (app-specific password from account.apple.com):
   `xcrun notarytool store-credentials gitdesk-notary --apple-id <apple-id> --team-id <TEAM_ID>`
4. Auto-updates (optional): `scripts/sparkle-setup.sh https://<where-you-host>/appcast.xml`, and back
   up the private key it creates.

Then `scripts/release.sh` produces `build/release/GitDesk-<version>.dmg` (signed, notarized, stapled)
and, with auto-updates set up, `build/updates/appcast.xml`. `scripts/release.sh --publish` also
creates the GitHub release `v<version>` on `GITHUB_REPOSITORY` with both files attached. Bump
`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `Support/GitDesk.xcconfig` for each release.

### How updates are hosted

Everything lives on GitHub Releases of `GITHUB_REPOSITORY` (currently `aataer/GitDesk`), no server
needed. The app's feed URL is `https://github.com/aataer/GitDesk/releases/latest/download/appcast.xml`,
which GitHub always redirects to the newest release's `appcast.xml`; that file lists every version and
points at each release's DMG. The repository must be **public** so the app can download them.
Keep `build/updates/` between releases (it holds the previous DMGs `generate_appcast` uses to list
older versions and build delta updates).

## Security and privacy

No telemetry, no analytics, no accounts. GitDesk asks before running anything a repository's own
settings would run, and it only talks to your git remotes, your GitHub/GitLab/Bitbucket/Azure DevOps
host when you use those features, Anthropic only if you choose Claude for commit message suggestions,
and GitHub for updates if you allow it. Details and how to report a vulnerability:
[SECURITY.md](SECURITY.md).

## Contributing

Issues and pull requests are welcome.

- Run `swift test` before sending a change; CI runs it plus both app builds.
- Code follows the rules in [the engineering notes](#architecture): Swift 6 strict concurrency,
  `@Observable` models, no work in `body`, a menu command and keyboard path for every action.
- New user-facing text: run `scripts/update-strings.sh`, then add the Turkish translation in
  `Support/Resources/Localizable.xcstrings` (Xcode's String Catalog editor).

## License

GitDesk is released under the [MIT License](LICENSE). It is inspired by
[Git Extensions](https://github.com/gitextensions/gitextensions) but contains none of its code.
Auto-updates use [Sparkle](https://sparkle-project.org) (MIT).
