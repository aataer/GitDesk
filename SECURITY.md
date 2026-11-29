# Security and privacy

## Reporting a vulnerability

Please report security problems privately through GitHub: **Security ▸ Report a vulnerability** on
this repository. Don't open a public issue for them. You'll get an answer within a few days.

## Privacy: what GitDesk sends, and where

GitDesk has **no telemetry, analytics, crash reporting, accounts or ads**. It makes network
connections only in these cases:

| When | To | What |
|---|---|---|
| You fetch, pull, push or clone | The remotes configured in your repository | Git itself does this, exactly as on the command line. |
| You open *Pull Requests*, review or create one, or open *Settings ▸ Accounts* | The GitHub, GitLab, Bitbucket (`api.bitbucket.org`) or Azure DevOps (`dev.azure.com`) API of your `origin` remote only | REST API requests. Your token is sent only to that host, over HTTPS, with no cache or cookies, and redirects to any other host are refused. Comments and descriptions are shown as plain text: no images, avatars or other content is loaded from anywhere, so nothing can track that you read them. |
| You select a commit in History | The same API, for the commit's CI status | Only if you saved an account for that host (otherwise only when you click *Show*). |
| You click *Fetch and Show Files* on a pull request | Your `origin` remote | A normal `git fetch` of that pull request's branch. |
| You click ✨ (suggest a commit message) **with Claude selected** in Settings ▸ AI | `api.anthropic.com` | The staged diff and your last 10 commit titles, with your own API key. GitDesk asks before the first time. With the default on-device model (Apple Intelligence) nothing leaves your Mac; with AI off nothing is generated. |
| You allowed automatic update checks (GitDesk asks on its second launch), or you choose *Check for Updates…* | `github.com` (this repository's releases) | A normal HTTPS request for the update feed. No system profile is sent. |

Nothing else leaves your Mac. Data GitDesk keeps locally:

- **Preferences** (recent repositories, settings, window sizes, repositories you chose to trust) in
  GitDesk's user defaults.
- **Tokens and passwords** in the macOS Keychain, through git's own credential helper
  (`git credential`); GitDesk never writes them to disk or to logs. The Anthropic API key (only if you
  add one) is a Keychain item for this Mac only (not synced).
- **Logs** in the macOS unified log, with file paths and error details redacted (`<private>`).

## Security model

GitDesk runs the `git` command-line tool, so it inherits git's behavior — including git's safety
checks such as `safe.directory` (git refuses repositories owned by another user). On top of that:

**Opening a repository never runs code from it without asking.**
A repository folder that someone else prepared (a downloaded archive, a USB stick) can contain
settings or hooks that make git run programs, even for a simple `git status`. Repositories you
clone can't contain these, because clone never copies `.git/config` or hooks. GitDesk:

- always disables `core.fsmonitor` programs (git would run them on every `status`);
- always disables `textconv` and external diff programs when showing diffs and blame;
- never allows the `ext::` transport (it runs arbitrary commands);
- before running any git command in a repository, checks its own config (including per-worktree
  `config.worktree`) for settings that run programs (filters, hooks path, ssh command, credential
  helpers, includes, …) and for executable hooks (in the shared git directory, also for linked
  worktrees). If there are any, it lists them and asks you to trust the repository. Nothing runs until
  you agree, and it asks again whenever those settings change.

Once you trust a repository, its hooks and filters run during commits, checkouts and the like, just
as they do on the command line.

**Files.** GitDesk refuses to read or write working-tree files through symbolic links or outside the
repository (so a crafted merge conflict can't make it overwrite, say, `~/.ssh/authorized_keys`).
Discarded new files go to the Trash. *Open* never launches apps, scripts or other executables from a
repository; it shows them in Finder instead.

**Links.** Only `https` links are opened, so a server can't make GitDesk launch apps or open local
files. Text from servers (pull request descriptions, comments, CI details) is never interpreted as
Markdown or HTML.

**Remote URLs.** A repository's `origin` URL is only used for API requests when its host is a plain
host name; anything else (line breaks, paths in the host) is ignored, so a crafted remote can't redirect
your token or inject fields into git's credential lookup. Branch names from servers are validated
before GitDesk uses them in git commands.

**Submodules and worktrees.** Opening a submodule or worktree in its own window goes through the same
trust check. Downloading submodules uses git's own protocol rules (`ext::` is never allowed; local
`file://` sources are refused unless you allowed them in git).

**AI suggestions.** Nothing about your code is sent anywhere unless you pick Claude in Settings ▸ AI,
add your own key, and click ✨. The model's answer only fills the message fields for you to review.

**Credentials.** When git or ssh needs a password, token, passphrase or a host-key confirmation,
GitDesk shows a native dialog (`GIT_ASKPASS` / `SSH_ASKPASS`) and passes the answer only to git.
It never shows or logs secrets, and looking up a token for the API never pops up a sign-in.

**Updates.** Releases are signed with a Developer ID certificate and notarized by Apple. Updates are
delivered with [Sparkle](https://sparkle-project.org): the update feed itself is signed, and every
update must carry an EdDSA signature from GitDesk's private key, verified before it is even
unpacked. A compromised download host alone can't ship a malicious update.

**App.** GitDesk uses the hardened runtime with no extra entitlements. It is not sandboxed, because
it has to run `git` on any folder you choose (the Mac App Store sandbox doesn't allow that).
