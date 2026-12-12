# AGENTS.md

Chezmoi dotfiles source repository. Targets: Linux (Debian family and Arch,
with omarchy as the Arch reference), macOS, and native Windows.

## Daily dotfiles workflow

Keep shared configuration in this repository. Preserve user settings outside
the managed scope. Use templates for platform differences, as specified below.

Use `chezmoi -S <repo>` for this checkout. Replace `<repo>` with its absolute
path. The default source directory can point to a different checkout.
In the commands below, `<target>` is a destination path, such as `~/.zshrc`.

1. Inspect changes with `git diff` and `chezmoi -S <repo> status`.
   Use `chezmoi -S <repo> source-path <target>` to find its source file.
2. Edit the source file here, or use `chezmoi -S <repo> edit <target>`.
   For a new target, use `chezmoi -S <repo> add <target>`.
   To import local edits to a managed file, use
   `chezmoi -S <repo> re-add <target>`. This command skips templates;
   edit their source directly. Review the source diff after each import.
3. Inspect rendered content with `chezmoi -S <repo> cat <target>` and
   pending changes with `chezmoi -S <repo> diff`. Run the affected tests.
   Preview a full apply with `chezmoi -S <repo> apply --dry-run --verbose`.
4. Apply the requested scope with `chezmoi -S <repo> apply <target>`.
   Omit `<target>` only for a full apply, which can also run install scripts.
   The Windows host approval requirement below still applies.
   Check the remaining differences after apply.
5. Review `git diff` before committing and pushing the source changes
   within the user's requested scope. To receive changes, pull the source
   with Git, then repeat the preview and apply steps. `chezmoi update`
   combines pull and apply; the same apply restrictions apply to it.

To stop managing a file while keeping its local copy, use
`chezmoi -S <repo> forget <target>`.

## Required checks

Run `tests/agent_instructions_test.py` after changes to
`.chezmoitemplates/agent-instructions.md`. It checks that `~/.claude/CLAUDE.md`
and `~/.codex/AGENTS.md` render identically and stay within the word budget.

Run `tests/harness_test.py` after changes to `tests/run.sh`, `tests/lib.sh`,
or `tests/fixtures/os-*.toml`. It is the regression suite for the test
harness itself: the runner counts measured assertions rather than `# SKIP`
ones, and every Linux fixture pins `distroLikeOverride`. Each case is paired with a mutant of the script under
test that must go green without the fix. Exit code 1 means an assertion
failed. Exit code 2 means the check could not run.

Run `tests/recall_sessions_test.py` after changes to
`dot_agents/skills/recall/scripts/recall_sessions.py` or
`tests/fixtures/recall/`. It builds Claude, Codex, and Cursor home directories
from the hand-written fixtures and checks injected-text filtering, assistant
turn deduplication by `message.id`, subagent skipping, project and mtime
scoping, and both output formats. Same exit codes as above.

`dot_agents/skills/recall/evals/` holds `claude plugin eval` cases for the
recall skill. They cost API calls, so they are not a required check. Run them
from the skill directory after changing `SKILL.md` or the script's output:
`claude plugin eval . --scaffold --allow-tools Bash --no-publish --output-dir <dir>`.
`--scaffold` is required: each case builds its fixture home directory in the
agent's temporary cwd from `evals/fixtures/`, and the case directory is only
reachable through `$0` inside `scaffold.sh`. `allowed_tools` cannot list Bash,
so the operator grant on the command line is what lets the agent run the script.

Run `tests/mesh_test.py` after changes to `mesh/`. It generates throwaway
keys with `ssh-keygen` and never reads the real `~/.ssh` or the registry.
Same exit codes as above.

## Platform selection

Use `.chezmoitemplates/platform.toml` as the only source of OS and
distribution decisions. Callers use
`{{- $p := includeTemplate "platform.toml" . | fromToml -}}` and read
`$p.os`, `$p.arch`, `$p.isWindows`, `$p.isPosix`, `$p.brewPrefix`,
`$p.distro`, or `$p.pkgManager`. Do not use `eq .chezmoi.os "..."` or
`.chezmoi.osRelease` elsewhere.

`$p.distro` is `.chezmoi.osRelease.id` on Linux and empty elsewhere.
`$p.pkgManager` is `pacman` on the Arch family, `apt` on other Linux, and
empty on macOS and Windows. The Arch family is `ID=arch`, or an `ID_LIKE`
that contains the word `arch`: the ISO-installed omarchy 4.0.2 reports
`ID=omarchy` and `ID_LIKE=arch`, while the omarchy WSL image and plain Arch
report `ID=arch`. `$p.distro` keeps the raw id, so it is `omarchy` on the
ISO install. Do not branch on `eq $p.distro "arch"` or on `omarchy`; read
`$p.pkgManager`. `$p.brewPrefix` is empty on Windows and the Arch family.
A non-empty `$p.brewPrefix` is the only signal that a platform uses Homebrew.
Guard Homebrew scripts and the `brew shellenv` lines with
`ne $p.brewPrefix ""`, not with `$p.isPosix`.

The partial defines `osOverride`, `archOverride`, `distroOverride`, and
`distroLikeOverride` for tests. Use them to render all platforms on one host.
No macOS hardware is available. `tests/cases/L8` checks the OS overrides with
Windows chezmoi. `tests/sandbox/omarchy.sh` and `tests/sandbox/ssh.sh` check
that real chezmoi on the Arch family reaches the same `pkgManager` and
`brewPrefix` values as the `os-arch` and `os-omarchy` fixtures.

Do not run chezmoi apply against the current Windows host's actual user
environment without explicit user approval. Template rendering, tests in
redirected environments, and Windows Sandbox tests are permitted.

Use `.chezmoitemplates/versions.toml` for values shared by POSIX and Windows
scripts: the neovim version, LazyVim starter URL, marker filename, and
cc-statusline version.

## Encryption (age)

`.chezmoi.toml.tmpl` sets `encryption = "age"` and the `[age]` table only
when `.chezmoitemplates/age-recipient.txt` is non-empty and the machine is in
the SSH mesh (see below). The recipient must be
an `age1pq1` key (ML-KEM-768 + X25519): the repository is public, and its
ciphertext must resist future quantum attacks. Do not add classic `age1` or
SSH recipients; age refuses to mix them with `age1pq1` recipients anyway.
Do not set `useBuiltinAge = true`. Chezmoi v2.72.0's builtin age decrypts
post-quantum files but rejects `age1pq1` recipients when encrypting. To add or
change an encrypted file, use a machine with the `age` binary, version 1.3 or
later; it is in all three package lists. Decryption alone needs no binary.
Never commit the plaintext identity. Only `key.txt.age` belongs in the repo,
and `.chezmoiignore` keeps it out of `$HOME`.
`tests/cases/L3` fails when any file that `git add -A` would take holds a
plaintext age secret key, or when a file named like `mesh*.json*` does not
start with the age armor header.

## SSH mesh registry

`mesh/mesh.json.age` is the encrypted registry of SSH mesh machines: users,
addresses, user and host public keys, and the shared SSH policy. Its schema
and edit rules are in `docs/mesh-registry.md`. It stays in the source tree:
`.chezmoiignore` excludes `mesh/`, so apply never decrypts it and a new
machine without the identity can still apply. Read it with
`chezmoi decrypt`. Do not edit it by hand, and never write its plaintext
into the working tree.

The `mesh` tool is `mesh/mesh.py` (commands) and `mesh/meshcore.py`
(registry, rendering, apply): standard library only, run through
`uv run --script`. It stays in the source tree with the registry. The
POSIX launcher `private_dot_local/bin/executable_mesh` and the `mesh` function in
the pwsh profile find it with `chezmoi source-path`; `.chezmoiignore` drops
`.local` on Windows. `uv` is in all three package lists for this reason.
Keep the `private_` prefix: macOS creates `~/.local` as 0700, and
`dot_local` would make apply widen it to 0755.

`main` accepts changes only through a PR. Registry commands commit to the
local `main`; `mesh publish` pushes those commits to `mesh/rev-<N>`, opens
and merges the PR with `gh`, then applies every active machine over ssh.
It refuses commits that touch anything besides `mesh/mesh.json.age`.
`mesh harden` installs the sshd drop-in, checks `sshd -T` against the
policy, and restores the previous file on any failure.

Mesh membership is per machine: `data.mesh` in the chezmoi config, read
through `$p.meshMember` from `platform.toml`. A config without the key
counts as a member, which keeps machines set up before the switch unchanged.
`.chezmoi.toml.tmpl` asks once with `promptBoolOnce`, and only when stdin is
a terminal: without one, chezmoi v2.72.0 fails the whole init at the prompt.
A non-member gets no `encryption`/`[age]` config, no identity restore, and
no launcher or pwsh `mesh` function; `uv` and `age` still install. Gate any
new mesh-only target on `$p.meshMember`. `tests/fixtures/os-*-nomesh.toml`
cover the non-member side. Render `.chezmoi.toml.tmpl` in tests with
`render_config`: `promptBoolOnce` exists only under `--init`.

## Install scripts (`.chezmoiscripts/`)

Wrap each complete script in a platform guard. On other platforms, render
it empty. Chezmoi skips empty scripts. A non-empty `.sh` on Windows stops
apply with `%1 is not a valid Win32 application`.
Do not use `.chezmoiignore` for platform isolation: it removes the script
from all platforms. See `docs/research/windows-native-support.md`, section 1.

Chezmoi runs `.ps1` through `pwsh -NoLogo -File` on Linux and Windows.
PowerShell scripts also need platform guards.

Keep the Windows `.ps1` interpreter configuration in `.chezmoi.toml.tmpl`.
The `[interpreters.ps1]` block permits scripts under `ExecutionPolicy Restricted`
for the spawned process only. It sets `-NoProfile` to prevent loading
the profile that this repository installs. Chezmoi writes rendered scripts
to `%TEMP%`. The configuration from `chezmoi init` applies to scripts in the
same `init --apply` run. Do not call `Set-ExecutionPolicy` from `init.ps1`.
See `docs/research/windows-native-support.md`, section 1.6.

Keep the POSIX and Windows scripts consistent:

- `00-age-identity`: Restore `~/.config/chezmoi/key.txt`, the age identity
  for `encrypted_` files, from `key.txt.age` in the source root. That file is
  the identity encrypted with a passphrase (scrypt); the passphrase is kept
  outside the repo. The script runs only when the identity is missing. It
  prints its own labelled prompt and pipes the line to
  `chezmoi --no-tty age decrypt --passphrase`, which reads it from stdin:
  chezmoi's own full-screen prompt did not render inside a script on Windows.
  It allows three attempts. It needs no `age` binary and can precede the
  package scripts. The POSIX script turns echo off before printing the label. Without a terminal it warns and exits 0; the
  encrypted files then fail with an error that names the missing identity.
  Keep `run_before_` on both platforms, so a skipped restore is retried. A
  targeted `chezmoi apply <target>` does not run scripts; restore with a full
  apply. The Windows script removes inherited ACL entries from the identity.
- `05-wsl-user-runtime-dir`: Guard with `.isWSL`. Run
  `loginctl enable-linger` once so logind creates `/run/user/<uid>` at boot.
  WSL exports `XDG_RUNTIME_DIR` but does not create the directory through PAM.
  On chezmoi v2.72.0, this caused `update`, `git`, and `cd` to fail with
  `mkdir /run/user/1000: permission denied`; `apply` used a different path.
  Do not add an `XDG_RUNTIME_DIR` fallback to `.zshrc`. It would cover only
  processes started from zsh.
- `10-install-packages`: Install Linux OS prerequisites only. The apt branch
  installs `zsh git curl` and Homebrew installer requirements. The pacman
  branch installs `zsh git curl base-devel`. Do not add tools here.
- `30-install-brew-packages`: Keep the POSIX tool list here so Debian and
  macOS receive the same tools. Add new tools here, to
  `30-install-pacman-packages` for Arch, and to `30-install-winget-packages`
  for Windows.
- `30-install-pacman-packages`: The pacman tool list. It equals the brew list
  plus `neovim`, because Arch installs neovim through pacman. `tests/cases/L2`
  compares the two lists. All names are in the official `core` and `extra`
  repositories; do not add AUR packages. Both pacman scripts include
  `.chezmoitemplates/pacman-install.sh`, which runs only
  `pacman -S --needed --noconfirm`. Do not add `-Sy`, `-Syu`, `-R`, or
  `--overwrite`. A package database that is stale or was never synced stops the
  script with a message naming both causes, the empty keyring of a fresh image,
  and the README section that holds the commands. L2 asserts that the rendered
  script never contains `pacman -Sy`, so keep the exact commands out of it.
- `30-install-winget-packages`: Do not add `Microsoft.PowerShell` or `Git.Git`.
  They belong in `init.ps1`: chezmoi needs git to clone and pwsh 7 to run scripts.
- `30-install-winget-packages` and `init.ps1`: When `winget install` exits
  with `0x8A15007D` (`ADMIN_CONTEXT_ACTION_PROHIBITED`), retry once with
  `--scope machine`. Since winget 1.30.320 (winget-cli PR #6634), a
  UAC-elevated process may not install a user-scope portable package; machine
  scope is writable only by administrators and is allowed. An ssh logon token
  does not count as UAC elevation. `windows-path.ps1` and `init.ps1` therefore
  also put `%ProgramFiles%\WinGet\Links` on PATH, before the user-scope Links.
- `35-install-ps-modules`: Install Windows PowerShell Gallery modules that
  winget does not provide. The current module is PSFzf.
- `40-git-lfs`: Keep `run_onchange_after_` on both platforms.
  `git lfs install` must follow `create_empty_dot_gitconfig` so it writes
  `~/.gitconfig`, not the managed `~/.config/git/config`. The `brew shellenv`
  line renders only when `$p.brewPrefix` is non-empty; on Arch, git-lfs comes
  from pacman and is on PATH.
- `50-neovim`: On the Arch family, neovim comes from pacman and the
  `versions.toml` pin does not apply. The script has no mise section there.
  At run time it checks `pacman -Q omarchy-nvim`. When the package is
  present, omarchy supplies its LazyVim configuration in `~/.config/nvim`,
  and the script exits without backing up, moving, or replacing that
  directory. The managed `lua/plugins/completion.lua` is applied on top of
  it. When the package is absent, this is plain Arch, and the starter clone
  below runs as on Debian. Detect omarchy only through this run-time check,
  never through `ID=omarchy` in a template. `tests/cases/L7` runs both
  branches with a stub `pacman`.
- `50-neovim`: On Homebrew platforms, install neovim through mise at the
  version in `versions.toml`. Read the script's version comment before an
  update.
  Clone the LazyVim starter from `main` once into `~/.config/nvim`, then
  remove its `.git`. This clone has no pinned ref or checksum, as on POSIX
  before Windows support. It and the `.oh-my-zsh` tarball are exceptions
  to the external download pinning rule.
- `50-neovim`: Before installation, move existing `~/.config/nvim`,
  `~/.local/share/nvim`, `~/.local/state/nvim`, and `~/.cache/nvim` to `.bak`.
  Do not delete them. The `.chezmoi-lazyvim-starter` marker prevents repeated
  backups of the user's configuration. Windows backs up three directories:
  `stdpath("state")` and `stdpath("log")` share `stdpath("data")`.
- `50-neovim`: Keep `run_before_` on both platforms. The clone must precede
  managed files under `private_dot_config/nvim/` because git requires an
  empty target. Plain `run_` also restores neovim after user removal.
  `run_onchange_` would require clearing both `scriptState` and `entryState`
  to repeat an unchanged script. Do not use `exact`; unmanaged files remain
  available for the user to edit.
- `55-cc-statusline`: Install cc-statusline through mise's `github:` backend
  at the version in `versions.toml`. Then copy the binary to
  `~/.claude/cc-statusline/`, the path that `dot_claude/modify_settings.json`
  writes into `statusLine.command`. Do not point `statusLine.command` into
  the mise directory: `mise where` contains the version, `mise upgrade`
  deletes old version directories, and on Windows mise writes `latest` as a
  plain file. Claude Code runs the binary every second, and a running binary
  cannot be overwritten. Replace it through a rename in the same directory.
  Keep `run_after_` on both platforms, so a removed binary is restored.
- `56-apm-go`: Install `github:gn00678465/apm-go` through `mise use --global`
  with the `[prerelease=true]` tool option and the `apmGo` prefix from
  `versions.toml`; mise writes the inline table into the global
  `config.toml`. Before `mise use`, add the backend to
  `minimum_release_age_excludes` with `mise settings add`, only when
  `mise settings get` does not already list it as a quoted entry. Never use
  `mise settings set`: it replaces the user's existing entries.
  `tests/cases/L7` section G covers both scripts.
- `57-gitleaks`: Install gitleaks through `mise use --global` with the
  `aqua:gitleaks/gitleaks` backend at the version in `versions.toml`; aqua
  verifies the release checksum. Keep `run_after_` on both platforms, so a
  removed tool is restored.
- `60-pwsh-profile`: Resolve `$PROFILE.CurrentUserAllHosts` at run time and
  write a one-line loader there. Documents can be redirected to OneDrive;
  the target cannot be computed by a chezmoi path template. Keep the logic
  in `.chezmoitemplates/pwsh-profile-loader.ps1` so tests need no real profile.
- `90-neovim-update-check`: Report a neovim stable release newer than the
  `versions.toml` pin; never change the pin. Renders on Homebrew platforms
  and Windows, empty on the Arch family. Keep `run_after_` so it checks on
  every apply, and keep its noise limits: at most one `git ls-remote` a day,
  one desktop notification per upstream version (marked only after the
  notifier succeeds), one output line per apply, and exit 0 on every
  failure. Accept only `X.Y.Z` before a version reaches a notifier command.
  WSL and Windows show the toast through `powershell.exe` 5.1, because
  pwsh 7 cannot load WinRT types; the payload is
  `.chezmoitemplates/windows-toast.ps1`, which must stay ASCII-only.
  `tests/cases/L7` section F covers both scripts.

Before a Windows script uses an installed binary, include
`.chezmoitemplates/windows-path.ps1`. The process PATH does not reflect
tools installed by a preceding script.

Before a script uses a brew binary, run
`eval "$(<prefix>/bin/brew shellenv)"`. Chezmoi scripts do not inherit
the interactive shell PATH.

On Arch, `dot_zshrc.tmpl` and `dot_zprofile.tmpl` load omarchy's
`default/bash/env-bootstrap` instead of `brew shellenv`. It uses POSIX sh
syntax and sets `OMARCHY_PATH` and PATH. Do not load `default/bash/rc`; it is
bash-only. `/etc/omarchy.conf` is read first because a dev-link install keeps
omarchy in `~/.local/share/omarchy` instead of `/usr/share/omarchy`.
`~/.config/git/config` is fully managed on all platforms; on omarchy, this
replaces the file that the omarchy installer wrote.

`dot_zshrc.tmpl` turns on `SH_WORD_SPLIT` and turns off `EQUALS` and
`NOMATCH` only when `CLAUDECODE` is set. Claude Code runs its Bash tool
through the login shell and applies the options it captures from
`~/.zshrc`, while the model writes bash: unquoted `$var` that should split,
`echo =====`, and globs that match nothing. Keep the block after Oh My Zsh
and p10k, which expect zsh's defaults, and before `~/.zshrc.local`. Codex
runs `zsh -lc`, which does not read `~/.zshrc`, so this does not cover it.

Keep `init.ps1` and `tests/sandbox/_probe.ps1` ASCII-only, including comments.
Windows PowerShell 5.1 reads BOM-less scripts with the ANSI code page;
incorrectly decoded comments can cause parse errors. Scripts under
`.chezmoiscripts/` use pwsh 7, which reads UTF-8.

Keep `tree-sitter-cli` in the brew package list. LazyVim's nvim-treesitter
`main` branch runs `tree-sitter build` for each parser. Since version 0.27,
the `tree-sitter` formula supplies only the library. Without the CLI,
LazyVim installs mason's prebuilt binary, which requires glibc 2.39 and
fails on Debian 12 with glibc 2.36. The brew bottle uses brew's glibc.
Mason places its bin directory first on PATH inside nvim. An existing mason
copy at `~/.local/share/nvim/mason/packages/tree-sitter-cli` must be removed
before nvim can use brew's copy.

Keep `BrechtSanders.WinLibs.POSIX.UCRT` (gcc) in the Windows package list.
LazyVim also needs a C compiler. The nvim-treesitter requirement check
rejected zig even with version 0.16.0 on PATH. Do not restore `zig.zig`
as its compiler. See `docs/research/windows-native-support.md`, section 10.1.

Keep LF checkout rules in `.gitattributes`. Git for Windows with
`core.autocrlf=true` otherwise checks out CRLF, which chezmoi copies into
managed files. The `modify_` templates compare literal lines and do not
remove CR. `tests/cases/L3` checks this with `git check-attr eol`.

## `modify_` files

Keep both sources as modify-templates, starting with
`{{- /* chezmoi:modify-template */ -}}`. Chezmoi renders them on all platforms.
Do not convert them to shell scripts: chezmoi executes those, which fails
on Windows.

The codex rewriter inherits limitations from the original `awk` version.
Each managed key must be a bare key on one line under a plain `[tui]` header.
Known inputs that produce invalid TOML include:

- A multiline `status_line` array. The managed array has eight elements.
- `[[tui]]` or `["tui"]` headers.
- An inline `tui = { ... }` table.
- A quoted `"status_line" =` key.

This list is not exhaustive.

Preserve these outputs in unrelated tasks. A user request to fix a listed
defect authorizes the corresponding behavior change. Update its tests and
this limitation list together. Other applicable approval requirements
still apply.

## Tests

For routine changes, run affected tests and the required checks above.
Report checks that could not run.

`tests/run.sh` needs POSIX sh and chezmoi. Select layers with, for example,
`tests/run.sh L3 L6`.

| Layer | Check |
| --- | --- |
| L1 | Platform partial |
| L2 | Script render matrix |
| L3 | Managed targets and LF attributes |
| L4 | Syntax |
| L5 | Externals |
| L6 | Expected file output, including data preservation |
| L7 | Script behavior in a redirected environment |
| L8 | Platform overrides with Windows chezmoi |
| L11 | Exact rendered output for `init.ps1`, `_probe.ps1`, Windows scripts, and Arch zsh files |

L4, L7, and L8 skip without WSL interop. The other listed layers do not
require it. WSL renderings use the `os-wsl` fixture, which pins Linux, so
they run on any host.

L9 tests installation in a disposable environment. See
`tests/sandbox/README.md`:

- Arch family, WSL: Run `tests/sandbox/omarchy.sh --distro <name>`. It runs
  `_probe.sh` inside an existing Arch-family WSL distro. The launcher copies
  the source tree in through a pipe, runs the probe, and copies `/out` back
  to `.gate/l9-omarchy/`. The default user must be root or have passwordless
  sudo. The official Arch WSL image is root-only and has no pacman sync
  database; pass `--syu` so the launcher runs `pacman -Syu` once before the
  probe. Use `--syu` only on a distro you will rebuild. Without the flag the
  launcher never runs pacman. The probe does not remove packages on Arch.
- Arch family, ssh: Run `tests/sandbox/ssh.sh <user@host>` against the
  ISO-installed omarchy VM. Same pipeline as `omarchy.sh` over ssh. The
  target user needs key authentication and passwordless sudo. Results go to
  `.gate/l9-ssh/<host>/`.
- The probe reads `ID` and `ID_LIKE` to select the pacman path, and
  `pacman -Q omarchy-nvim` to select the omarchy checks. On plain Arch the
  omarchy checks skip and the LazyVim starter check runs instead.

- Windows: Run `_probe.ps1` in Windows Sandbox. Local mode uses `prepare.sh`
  and `sandbox.wsb` to test an unpushed tree. Remote mode uses `irm | iex`
  inside Sandbox to test a pushed branch. Only printed output remains
  after Sandbox closes.
- Linux: Run `_probe.sh` through `docker.sh` or `wsl.sh`.
  Docker uses `debian:12` without systemd, so linger and `chezmoi update`
  checks skip. The fresh `chezmoi-probe` WSL distro uses systemd to test
  the runtime directory fix. Both Linux probes also test a second apply,
  `chezmoi git`, and neovim removal and reinstallation.

`tests/run.sh` reports measured assertions separately from skipped ones. A
layer whose assertions are all `# SKIP` measured nothing and cannot go red
here; the runner names it in a `# skip-only 層` line. Only L4, L7 and L8 may be
skip-only — they have the declared WSL-interop precondition in the table
above. Any other layer that contributes nothing but skips is a failure: it
was disabled, not blocked by the environment.

## Research skill and subagent

`dot_agents/skills/research/` is the skill for Claude Code and Codex. Codex
reads `~/.agents/skills/` directly; Claude Code reads it through
`dot_claude/skills/symlink_research`.

Keep the `researcher` instructions in `.chezmoitemplates/research-protocol.md`.
`dot_claude/agents/researcher.md.tmpl` and `dot_codex/agents/researcher.toml.tmpl`
both include it. The TOML file wraps it in a `'''` literal string, so the
protocol must not contain `'''`.

Do not add `Agent` to the `tools` line of the Claude agent. Its absence is
what stops the nested research runs of the upstream skill
(mattpocock/skills issue #530). Codex has no per-agent tool list; there the
protocol's "do not spawn agents" line is the only guard.

## Skill names

Do not name a skill under `dot_agents/skills/` `adversarial-squad`, any
other name in spec-kitty's bundled skill registry, or a name that starts
with `spec-kitty-`. The spec-kitty CLI syncs `~/.claude/skills` and
`~/.agents/skills` after every CLI upgrade: it deletes and replaces
directories with registry names, including symlinks and their targets, and
deletes unknown `spec-kitty-*` directories.
