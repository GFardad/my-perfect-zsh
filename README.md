# My Perfect ZSH

**A fast, private, reversible Zsh configuration with pinned modules, a smart two-stage Tab, and zero network calls at startup.**

[Website](https://gfardad.github.io/my-perfect-zsh/) · [Quick start](#quick-start) · [Compare with Oh My Zsh](https://gfardad.github.io/my-perfect-zsh/oh-my-zsh-alternative.html) · [Fast-startup deep dive](https://gfardad.github.io/my-perfect-zsh/fast-zsh-startup.html) · [Zsh benchmark](https://gfardad.github.io/my-perfect-zsh/zsh-benchmark.html) · [Framework comparison](https://gfardad.github.io/my-perfect-zsh/zsh-framework-comparison.html) · [Design](docs/DESIGN.md) · [Releases](https://github.com/GFardad/my-perfect-zsh/releases) · [Verify releases](#verifying-releases) · [Discussions](https://github.com/GFardad/my-perfect-zsh/discussions) · [★ Star on GitHub](https://github.com/GFardad/my-perfect-zsh/stargazers)

[![CI](https://github.com/GFardad/my-perfect-zsh/actions/workflows/ci.yml/badge.svg?style=flat-square)](https://github.com/GFardad/my-perfect-zsh/actions/workflows/ci.yml)
[![Release](https://github.com/GFardad/my-perfect-zsh/actions/workflows/release.yml/badge.svg?style=flat-square)](https://github.com/GFardad/my-perfect-zsh/actions/workflows/release.yml)
[![GitHub release](https://img.shields.io/github/v/release/GFardad/my-perfect-zsh?style=flat-square&color=34d399)](https://github.com/GFardad/my-perfect-zsh/releases)
[![GitHub stars](https://img.shields.io/github/stars/GFardad/my-perfect-zsh?style=flat-square&color=38bdf8)](https://github.com/GFardad/my-perfect-zsh/stargazers)
[![License: MIT](https://img.shields.io/badge/license-MIT-34d399?style=flat-square)](LICENSE)
[![Platform: Linux](https://img.shields.io/badge/platform-Linux-34d399?style=flat-square)](https://github.com/GFardad/my-perfect-zsh#requirements)
[![Zsh 5.8+](https://img.shields.io/badge/zsh-5.8%2B-38bdf8?style=flat-square)](https://github.com/GFardad/my-perfect-zsh#requirements)

[![My Perfect ZSH terminal preview](docs/assets/readme-hero.png)](https://gfardad.github.io/my-perfect-zsh/)

<p align="center">
  <img src="docs/assets/demo.gif" alt="Animated demo of Smart Tab filling history, restoring the prefix for completion, and reversible restore points" width="720">
</p>

Built and maintained by [GFardad](https://github.com/GFardad).

A fast, coherent, publishable Zsh configuration built from pinned modules rather
than a plugin framework.

The configuration has one owner for completion, prompt, history, and reserved
keys. It starts without animation, network access, or background shell-mutating
initialization, and it keeps machine-specific policy outside the published core.

## Highlights

- Powerlevel10k as the sole prompt; no Starship or Oh My Zsh runtime.
- Local `vcs_info` status with no background gitstatus daemon or runtime download.
- Atuin for fuzzy history, fzf for file/directory search, fzf-tab for completion.
- zoxide for directory navigation, and zsh-autosuggestions driven by local Zsh history.
- Lazy, retryable `thefuck`, archive extraction, Bun completion, and system information.
- Bounded history with leading-whitespace suppression in Zsh (spaces and tabs)
  and the same policy in Atuin, including Atuin's preexec capture path.
- Exact source commits in `deps.lock`; optional binaries are version-checked.
- Machine-local configuration under `~/.config/my-perfect-zsh/`.

## Guides

- [Install on Ubuntu](https://gfardad.github.io/my-perfect-zsh/install-zsh-ubuntu.html)
- [Install on Arch Linux](https://gfardad.github.io/my-perfect-zsh/install-zsh-arch.html)
- [Make Zsh startup faster](https://gfardad.github.io/my-perfect-zsh/make-zsh-faster.html)
- [Smart two-stage Tab](https://gfardad.github.io/my-perfect-zsh/zsh-smart-tab.html)
- [Zsh startup benchmark](https://gfardad.github.io/my-perfect-zsh/zsh-benchmark.html) · [Framework comparison](https://gfardad.github.io/my-perfect-zsh/zsh-framework-comparison.html) · [Startup deep dive](https://gfardad.github.io/my-perfect-zsh/fast-zsh-startup.html)
- [Customising your shell](CUSTOMISING.md) · [Support and FAQ](SUPPORT.md) · [Documentation style guide](docs/documentation-style-guide.md)

## Quick start

```sh
git clone https://github.com/GFardad/my-perfect-zsh.git my-perfect-zsh
cd my-perfect-zsh
./scripts/installer
exec zsh
```

### Try it in a container or Codespaces

```sh
podman run --rm -it ghcr.io/gfardad/my-perfect-zsh
# or: docker run --rm -it ghcr.io/gfardad/my-perfect-zsh
```

[Open in GitHub Codespaces](https://codespaces.new/GFardad/my-perfect-zsh)

The container image runs Debian 13 with Zsh, Git, Atuin, zoxide, and fzf, plus a
demo user whose startup files link to the pinned configuration. It is a
disposable sandbox; for daily use install locally. The Codespaces devcontainer
runs the installer when the workspace is created.

One entry point. It detects the distribution and the terminal, installs the
system packages it can (prompting before `sudo`), installs the pinned
dependencies, applies the privacy-safe Atuin settings, and asks how to treat an
existing configuration:

| `--migration` value | Effect |
|---|---|
| `replace` | backs up `~/.zshrc`/`~/.zshenv` and relinks them to this repository |
| `replace-plus-keys` (`replace + keybinds`) | the same, and migrates your `bindkey` lines into `local.d/10-migrated.zsh` |
| `replace-plus-all` (`replace + keybinds + aliases/exports/options`) | the same, and also migrates aliases, exports, and options |
| `keep` | installs everything except the startup files; your config is untouched |

Backups of replaced startup files use preferred `~/.zshrc.pre-mpz` and
`~/.zshenv.pre-mpz` paths inside `$HOME`. When a preferred path already exists,
the installer creates a timestamped, collision-proof `.pre-mpz...` path instead
of overwriting it. The backup path is recorded, and `scripts/uninstall`
restores it (falling back to the preferred path when no record exists).
`--dry-run` prints the plan without changing anything; `--yes` runs unattended.
Without `--yes`, a non-interactive invocation must pass an explicit `--migration`;
it fails closed instead of silently choosing `replace`.

Migrated bindkeys land below `modules/keys.zsh`, which reasserts its owned
keys afterwards. A bindkey you had for one of those keys (`Ctrl-R`, `Ctrl-T`,
`Alt-C`, `Tab`, `Up`, `?`, `/`) therefore does not survive, and the installer
says so instead of writing a binding that would silently be ignored.

### The `mpz` command

The installer links `~/.local/bin/mpz` to this repository, so one command
covers everything after the install:

```sh
mpz status                 # links, repository HEAD, tool drift, restore points
mpz tui                    # the configuration wizard, interactive
mpz check                  # verify vendor commits and tested tool versions
mpz update                 # refresh the vendored plugins to deps.lock
mpz snapshot --label note  # capture the current state as a restore point
mpz restore list           # every restore point, newest first
mpz restore show <id>      # exactly what a restore would change
mpz restore latest         # roll back to the newest restore point
mpz uninstall              # restore the startup files this repository replaced
```

`mpz update` reports a tool whose version differs from `deps.lock` and stops,
because an untested binary is a real risk rather than a detail; pass
`--allow-drift` to accept it. `mpz install` re-runs the full installer.

## Restore points

`mpz snapshot` captures the state a revert has to put back: `~/.zshrc`,
`~/.zshenv`, `~/.p10k.zsh`, the Zsh history file, the Atuin configuration, and
the machine-local configuration directory. Restore points live outside the
repository, in `$XDG_STATE_HOME/my-perfect-zsh/snapshots`, so deleting the clone
keeps them.

Each point is a directory with a manifest (the captured paths, their modes and
checksums) and a copy of every regular file. Managed trees also record symlink
targets and special entries (FIFOs, sockets, and device nodes) so pre-existing
entries are not mistaken for post-snapshot additions. A restore writes captured
files and symlinks back, recreates a missing or replaced FIFO with its captured
mode, and keeps pre-existing sockets and device nodes when they are still
present; because a socket or device node cannot be recreated safely, a missing
or changed one is left untouched with a warning. The restore removes entries
that were created after the snapshot, so it is a real revert rather than a
partial one. `mpz restore show <id>` previews the files, symlinks, special
entries, and per-tree entry counts, and lists every concrete post-snapshot tree
entry that will be removed. Manifests are validated against the known
startup/history files and declared managed trees, so a crafted manifest cannot
write or prune arbitrary paths under HOME. Every restore first snapshots the state it
replaces, so a revert is itself reversible. The Atuin database is data rather
than configuration, so it is captured only with `--with-atuin-db`.

A restore only writes inside `$HOME` and the XDG directories the runtime reads;
a manifest pointing anywhere else is refused.

The dependency work underneath is unchanged: `scripts/install` installs the
exact `vendor/` commits, verifies the tested Atuin, zoxide, and fzf versions,
and atomically applies the Atuin privacy settings. Atuin changes are first
written to an isolated candidate and parsed by the installed Atuin binary. The
active configuration is replaced only after every privacy key and the exact
`^\s+` history filter validate. Startup-file backups use collision-proof names,
including when a preferred backup path is a dangling symlink.

Use `./scripts/install --no-link` to install dependencies without changing
startup files. When the full installer attempts system package installation, it
accepts distro-provided tool versions that differ from `deps.lock` by passing
`--allow-version-drift` to `scripts/install`; `mpz check` and
`./scripts/install --check` stay strict. If you install tools yourself (for
example with `--no-system-deps`) and their versions differ from `deps.lock`,
pass `--allow-version-drift` explicitly.

## Requirements

- Linux (the supported runtime; the test suite and release pipeline target Linux)
- Zsh 5.8 or newer
- Git
- Atuin, zoxide, and fzf for the complete interface
- Bun and thefuck are optional and load only when first used

Startup never downloads or evaluates downloaded shell code; it evaluates only
output from locally installed, trusted binaries. Only the installer contacts
GitHub, and only to fetch pinned checkouts.

## Key ownership

| Key | Action | Fallback |
|---|---|---|
| `Ctrl-R` | Atuin fuzzy history | fzf history, then unbound |
| `Ctrl-T` | fzf file picker | unbound |
| `Alt-C` | fzf directory picker | unbound |
| `Tab` | fill newest matching history, then fzf-tab completion | fill matching history, then native Zsh completion |
| `Up` | native Zsh history | always available |
| `?` | literal text insertion | no Atuin AI binding |
| `/` in vi command mode | native vi history search | always available |
| `z` / `zi` | zoxide navigation | unavailable without zoxide |

The reserved-key table in `modules/keys.zsh` is final for the widgets it owns.
`modules/syntax.zsh` and `modules/word-motion.zsh` load later by design, so
their widgets are not wrapped.

`Tab` is a two-stage widget. When the text before the cursor matches history,
the first press fills the newest matching entry and moves the cursor to the end;
the second press restores the typed buffer and cursor, then invokes completion.
Any edit between presses starts a fresh first press. When the completion word
matches more than `MPZ_TAB_FILE_LIMIT` files (default `200`), the shell asks for
confirmation before listing candidates; native completion uses `LISTMAX` and
`list-prompt` for the same guard.

## Word motion and clipboard

`modules/word-motion.zsh` owns word motion, shift-selection, and system
clipboard copy/paste. A word is a maximal run of non-blank characters, so
symbols stay inside the word they sit in: `foo/bar_baz`, `--flag=x`,
`err:12:30` and `&&` are each one unit, for motion, kill, and selection alike.

| Key | Action |
|---|---|
| `Ctrl-Left` / `Ctrl-Right` | move one word |
| `Alt-Left` / `Alt-Right` | move one word (same rule) |
| `Ctrl-Backspace` | kill one word backward |
| `Ctrl-Delete` | kill one word forward |
| `Ctrl-Shift-Left` / `Ctrl-Shift-Right` | grow or shrink a word selection |
| `Shift-Left` / `Shift-Right` | grow or shrink a character selection |
| `Alt-Shift-C` / `Ctrl-Insert` | copy the active selection to the system clipboard (selection stays active) |
| `Alt-Shift-V` / `Ctrl-Shift-Insert` / `Alt-Insert` | paste the system clipboard literally at the cursor |

Every common terminal spelling of the motion, selection, and kill keys is bound
in the `emacs`, `viins`, and `vicmd` keymaps. `main` is Zsh's alias for `emacs`,
so it inherits those bindings; the clipboard copy and paste sequences are also
bound explicitly in `main`. The shell therefore edits consistently across
modes. The plain arrows clear an active selection instead of extending it.
Paste strips only a single trailing newline while keeping interior newlines and
moves the cursor to the end of the inserted text.

Clipboard backend detection runs lazily on first use and is cached for the
session (zero startup cost): Wayland (`wl-copy`/`wl-paste`) is preferred when
`WAYLAND_DISPLAY` is set, then X11/XWayland (`xclip`), then WSL2 (`clip.exe` for
copy and `powershell.exe` or `pwsh.exe` with `Get-Clipboard -Raw` for paste when
both commands are available), then a copy-only OSC 52 escape to the controlling
terminal (for SSH or minimal environments), and finally a quiet no-op if no
backend is available. This precedence is internal to the shell. OSC 52 is
copy-only and requires terminal support, so without `wl-paste`, `xclip`, or the
WSL commands paste is a quiet no-op. WSL paste removes one trailing Windows
`\r\n` (or one trailing `\r`/`\n`) while keeping interior newlines intact.

### Terminal compatibility

Terminal key handling decides whether a chord reaches ZLE; the bindings above
are the shell side of that contract. Check your terminal's mappings before
relying on a chord.

| Terminal | Status | What to expect |
|---|---|---|
| kitty | Checked against kitty 0.51.1 and a config with `map ctrl+shift+c copy_to_clipboard` / `map ctrl+shift+v paste_from_clipboard` | kitty consumes `Ctrl-Shift-C`/`Ctrl-Shift-V` before ZLE. The default `Alt-Shift-C`/`V`, `Ctrl-Insert`, `Alt-Insert`, and `Ctrl-Shift-Insert` bindings are not kitty defaults, so start there. To forward `Ctrl-Shift-C`/`V`, follow `config/word-motion.zsh.example` and set the overrides below. |
| xterm / `xterm-256color` | Automated PTY and ZLE key-dispatch tests exercise copy/paste, word motion, and selection encodings with `TERM=xterm-256color`; no interactive xterm terminal-mapping test | The shell bindings are exercised under this `TERM`. Whether `Ctrl-Shift` chords or `Shift-Insert` reach ZLE depends on your xterm translations; use the default chords or explicit overrides. |
| WezTerm, Ghostty, Alacritty | Shell-side PTY dispatch is automated and interactive startup is tested under available `wezterm`, `alacritty`, and `xterm-kitty` terminfo entries (`xterm-ghostty` is skipped when terminfo is missing). GUI terminal apps themselves remain unverified. | Expected to forward `Alt-Shift` chords and modified arrows, while `Ctrl-Shift` chords or `Shift-Insert` may be intercepted by default. Test before relying on them and use overrides if needed. |

`Ctrl-Shift-C`, `Ctrl-Shift-V`, and `Shift-Insert` are not bound by default
because terminals such as kitty intercept them before they reach ZLE.
`MPZ_COPY_KEYS` and `MPZ_PASTE_KEYS` replace the default sequence lists, so
include every default sequence you want to keep. For example, to add
`Ctrl-Shift-C`/`V` after forwarding them in kitty (see
`config/word-motion.zsh.example` for the terminal-side forwarding):

```zsh
# ~/.config/my-perfect-zsh/local.d/10-word-motion.zsh
typeset -ga MPZ_COPY_KEYS=('\eC' '^[[99;4u' '^[[67;4u' '^[[27;4;67~' '^[[2;5~' '^[[2\^' '^[[99;6u')
typeset -ga MPZ_PASTE_KEYS=('\eV' '^[[118;4u' '^[[86;4u' '^[[27;4;86~' '^[[2;6~' '^[[2;3~' '^[[118;6u')
```

Set `MPZ_CLIPBOARD=0` to disable only clipboard bindings, or
`MPZ_WORD_MOTION=0` to fall back to Zsh's built-in word handling.

## Architecture

```text
.zshenv                       global-RC gate
.zshrc                        ordered module interface
modules/bootstrap.zsh         paths and dependency seam
modules/options.zsh           curated Zsh options
modules/local.zsh             machine-local configuration seam
modules/history.zsh           bounded private history
modules/completion.zsh        audited compinit, fzf-tab, deferred Bun
modules/navigation.zsh        zoxide and fzf widgets
modules/history-ui.zsh        Atuin and autosuggestions
modules/prompt.zsh            Powerlevel10k
modules/lazy-tools.zsh        one-shot wrappers
modules/keys.zsh              final reserved-key enforcement
modules/syntax.zsh            fast-syntax-highlighting
modules/word-motion.zsh       word motion, shift-selection, and clipboard copy/paste
config/p10k.zsh               compact prompt policy
config/atuin/config.toml      privacy-safe defaults
deps.lock                     exact source and tool versions
scripts/                      installer, install, rollback, history import, wizard, benchmark
tests/                        smoke, PTY, installer, wizard, and performance checks
```

The explicit source list is the interface. Each module owns one concern and
keeps implementation details out of the entry point.

## Local configuration

The published core contains no personal aliases, paths, IDE launchers, VPN
configuration, paste services, or tool initialization. Put those in either:

- `~/.config/my-perfect-zsh/local.zsh`, or
- `~/.config/my-perfect-zsh/local.d/*.zsh`.

Repository-local `config/local.d/` is also supported and ignored by Git. Local
files are sourced in lexical order with stdout suppressed, so they cannot
corrupt Powerlevel10k's instant prompt. The final reserved keymap is applied
after local files, preventing them from stealing owned keys.

See `config/local.zsh.example` for the interface.

### Configuration wizard

`scripts/wizard` customizes machine-local settings without hand-editing files:

```sh
./scripts/wizard --show                                    # current settings
./scripts/wizard --set history_size=20000 --print          # preview, changes nothing
./scripts/wizard --set prompt_right_elements=status,time --apply
./scripts/wizard --set history_file="$HOME/.zsh_history" --set history_save=50000
./scripts/wizard --set word_motion=off --set clipboard=on
./scripts/wizard --set 'copy_keys=\eC,^[[1;5C' --apply
./scripts/wizard --set p10k_transient_prompt=always --apply
./scripts/wizard --set atuin_search_mode=prefix --set atuin_keymap_mode=vim-normal
./scripts/wizard --tui                                    # interactive menu
```

It manages three groups. The Zsh group covers the history parameters
(`HISTSIZE`, `HISTFILE`, `SAVEHIST`), the prompt element lists, the
autosuggestion colour, and the word-motion and clipboard knobs
(`MPZ_WORD_MOTION`, `MPZ_CLIPBOARD`, `MPZ_COPY_KEYS`, `MPZ_PASTE_KEYS`,
`MPZ_CLIPBOARD_WL_COPY`, `MPZ_CLIPBOARD_WL_PASTE`, `MPZ_CLIPBOARD_XCLIP`,
`MPZ_CLIPBOARD_TTY`). The Powerlevel10k group covers the icon set, instant and
transient prompts, prompt characters, segment colours, directory shortening,
the context template, and the clock format. The Atuin group covers
`search_mode`, `filter_mode`, `keymap_mode`, `inline_height`, `show_preview`,
`exit_mode`, `sync_address`, and `dialect`. Shell options and the final keymap
remain owned by `modules/options.zsh` and `modules/keys.zsh`.

It writes `<config dir>/local.d/50-wizard.zsh` (mode `600`), and only when Atuin
settings change it also writes `$ATUIN_CONFIG_DIR/config.toml` (or the XDG
default) through the `atuin` binary, keeping a `config.toml.pre-wizard`
backup. Atuin's installer-owned privacy keys (`auto_sync`, `update_check`,
`secrets_filter`, `history_filter`) are never touched. Preview is the default,
so a change is always shown before it is applied, and the preview is a
byte-exact unified diff of the files `--apply` will write. Every value is
validated first, and the candidate is loaded in an isolated Zsh and started in
an isolated HOME/XDG tree before it replaces the active file; an Atuin candidate
is staged in its own directory and checked with `atuin config set`,
`atuin config check`, and `atuin config get`. The generated Zsh file is
deterministic, so applying the same settings twice is a no-op. Nothing in the
wizard runs at startup.

The interactive menu opens with three sections (`1` Zsh, `2` Powerlevel10k,
`3` Atuin). Each section shows a one-line description for every setting, moves
with the arrow keys or `j`/`k`, edits with `Enter` (the prompt is pre-filled
with the current value), clears a Zsh setting with `x`, previews with `p`,
applies with `a`, and returns to the section menu with `b`. Colour is used only
when stdout is a terminal, so piped and scripted output stays plain text.

## Privacy and security

- `compaudit` remains enabled; completion runs exactly once and startup never prompts about insecure `fpath` entries.
- Atuin defaults to no automatic sync, no update checks, secret filtering, and
  fuzzy search. Commands whose first character is whitespace, including a tab,
  are excluded from Atuin history; Zsh history uses `HIST_IGNORE_SPACE` plus a
  `zshaddhistory` hook. An accept-line wrapper flags the raw leading-whitespace
  command before Zsh strips it, and the Atuin preexec hook honors that flag,
  because Atuin otherwise captures the stripped command.
- `GOSUMDB=off`, `GOPROXY=direct`, and unsafe leading-colon `PYTHONPATH` values
  are not part of the core.
- Shell code is evaluated only from locally installed, trusted binaries.
- Fast Syntax Highlighting's optional theme is seeded from the pinned checkout,
  preventing its built-in network fallback from running.
- Powerlevel10k's gitstatus daemon and auto-installer are disabled; prompt VCS
  status uses Zsh's local `vcs_info` implementation.
- `~/.zsh_history` can be imported once with `./scripts/import-history`.
  The importer treats backslash-continued lines as one logical command and
  excludes the entire record when its first character is whitespace.

Leading-whitespace suppression is a convenience, not a guarantee that secrets
cannot appear in output, process arguments, logs, prompts, or transcripts.

## Performance

The benchmark uses isolated XDG directories and a real login-interactive Zsh:

```sh
./scripts/benchmark.sh 30
```

The canonical idle reference run documented in [AUDIT.md](AUDIT.md), 30 warm
samples:

```text
cold:     224 ms   (budget 300 ms)
warm p50:  50 ms   (budget  60 ms)
warm p95:  59 ms   (budget  80 ms)
warm max:  63 ms
```

This is a quiet reference run, not a universal constant. A loaded shared host
records contention instead: the published comparison JSON from `v0.1.30`
(14-core host, load about 20) measured 292 ms cold and 74 ms warm p50 for this
configuration. Measure on your own hardware for a like-for-like number.

A loaded machine measures contention, not startup, so the benchmark refuses to
report when the one-minute load average exceeds twice the CPU count, and it
prints a note when the load exceeds the core count. `--ignore-load` forces a
measurement anyway, and `MPZ_LOAD_REFUSE_FACTOR` / `MPZ_LOAD_WARN_FACTOR` change
the limits. Any measured run also prints the load that produced the numbers.
Each shell sample is bounded by `MPZ_PERF_TIMEOUT` seconds (default 10), so a
wedged startup fails the benchmark instead of hanging it.

Warm shells cache the generated Atuin and worktrunk init scripts under
`$XDG_CACHE_HOME/my-perfect-zsh/` keyed by the resolved binary metadata and
zsh version, so an upgrade or modified binary regenerates them automatically.

### Fast startup mode

Set `MPZ_FAST_STARTUP=1` for a minimal startup critical path:

- completion initializes on the first completion `Tab` instead of at shell startup
  (a first `Tab` that only fills matching history still defers it);
- Atuin history and autosuggestions are not loaded eagerly; `Ctrl-R` falls back
  to the fzf history widget from the navigation module;
- fast-syntax-highlighting is omitted;
- worktrunk's shell integration is not evaluated;
- `MPZ_STARTUP_FASTFETCH=1` may print a compact fastfetch block
  (`--logo none --structure title:os:kernel:uptime:shell`); a full fastfetch
  is intentionally not used because it exceeds the startup budget.

The full feature set remains the default. On a separate NVMe install path this
mode measured 61–80 ms warm startup, with completion loading only when
requested. That environment differs from the 50 ms idle reference above, so the
numbers are not directly comparable and the mode was not faster than the
reference on that machine.

## Continuous integration and releases

Every push to `main` releases automatically. `release.yml` checks out the exact
pushed commit (`github.sha`), refuses to start if `main` has already moved,
bumps the patch version with `packaging/version bump`, and runs
`packaging/version check`. It then runs the full suite (`tests/run --no-perf`)
and the clean-HOME installer dry run on exactly that tree. Only after both pass
does it commit the refreshed `packaging/` tree as
`chore: release v<version> [skip ci]`, push the annotated `v<version>` tag
with an atomic push, build the source archive (with a SHA-256 checksum) and
the `.deb`, sign each artifact when the release signing secret is configured,
and publish a GitHub Release with generated notes. Signed files travel as
`.asc` alongside the artifacts they sign.
Releases share one serialized concurrency group (`queue: max`); a run whose
`main` moved aborts without tagging, and the queued run for the newer commit
releases it. If `main` is protected, the ruleset must let GitHub Actions push,
or use the recovery path below.

Pushing a `v*` tag republishes that tag without bumping: the same tests, build,
and idempotent release upload run again. Republishing requires a tag whose tree
contains `packaging/version` and its `check` support (`v0.1.5` and later).
Re-running a completed push job after `main` moved fails closed instead of
minting another version; run the Release workflow from the Actions tab with
`tag` set to the tag to republish. Dispatch without a tag releases the current
`main`, and when `main`'s tip already carries a matching `v<version>` tag,
`packaging/version head-tag` reuses that version: the run skips the bump and
commit and just republishes the existing release. `ci.yml` still runs static
checks, the full suite, and the installer dry run for every pull request, the
weekly schedule, and manual dispatch. The weekly and manual runs also include a
non-blocking startup benchmark report written to the workflow step summary. It
uploads the result as a `startup-perf` artifact, compares against the latest
previous scheduled or manual run when one exists, shows deltas in a table with
warnings for p50/p95 regressions over 25%, and records the measured load
(`--ignore-load`) alongside the canonical quiet reference row, so it is a trend
signal rather than a hard gate or the canonical quiet run. The distro smoke
workflow also runs a real NixOS container smoke test on both `x86_64` and
`aarch64` GitHub-hosted runners; container images are pinned by tag and digest,
and published demo images include build provenance and SBOM attestations.

CI installs the exact versions pinned in `deps.lock` (atuin 18.24.8, zoxide
0.10.0, fzf 0.75.0) from their release archives, verifies each archive by
SHA-256, and refuses to continue if a binary reports a different version. That
is why the version checks run green without `--allow-version-drift`. Vendored
checkouts are cached by `deps.lock` and verified by commit. The same checks run
locally:

```sh
./scripts/lint           # zsh -n, shellcheck, ruff, pyright
./tests/run --no-perf    # everything CI runs
```

When host distro tools differ from `deps.lock`, strict checks fail by design.
For contributor runs against distro packages, opt in to accepting drift; CI
remains strict:

```sh
MPZ_TEST_ALLOW_VERSION_DRIFT=1 ./tests/run --no-perf
```

This forwards `--allow-version-drift` in the smoke and installer checks and
filters only the expected tool-version drift warnings; vendor commits and all
other checks stay strict. The PTY-backed completion and Smart Tab suites
re-exec under `script` automatically when the invoking shell has no controlling
terminal.

The suite targets Linux: the smoke tests invoke `/usr/bin/zsh` directly, so the
pipeline runs on Ubuntu runners rather than macOS.

Publication beyond the GitHub release is credential-gated. Each gated step or
job checks its secret; when the secret is absent it prints a `::notice::` and
skips instead of failing the run:

| Secret | Enables | Without it |
|---|---|---|
| `RELEASE_GPG_PRIVATE_KEY` (optional `RELEASE_GPG_KEY_ID`) | `packaging/sign` signs every `dist/*` artifact and attaches the armored signature as `<artifact>.asc` | artifacts publish unsigned |
| `AUR_SSH_KEY` | `packaging/aur-publish` pushes the refreshed `packaging/aur` files after a release from `main` or a dispatch without a tag | the AUR job skips, and tag republishing leaves the AUR unchanged |
| `MIRROR_REMOTE` (optional `MIRROR_SSH_KEY`; SSH remotes require `MIRROR_SSH_KNOWN_HOSTS`) | the `mirror` job pushes the release tag and `main` to the remote with `packaging/mirror-push` | the mirror job skips |
| `LAUNCHPAD_PPA` plus `RELEASE_GPG_PRIVATE_KEY` (optional `RELEASE_GPG_KEY_ID`) | the `ppa` job builds and uploads the `3.0 (quilt)` source packages for Ubuntu `noble`, `resolute`, and `stonking` with `packaging/debian/ppa` and verifies Launchpad acceptance for each series | the PPA job skips |

`MIRROR_SSH_KNOWN_HOSTS` contains the public `known_hosts` line for the mirror
host. SSH mirror remotes fail closed without it instead of accepting a host key
learned from the network.

The signing step runs inside the release job before the GitHub release is
published, so the `.asc` signatures are attached next to `.tar.gz`, `.sha256`,
`.deb`, and `.deb.sha256` artifacts. The mirror job runs for every release,
including a tag republish. The PPA job runs when the release bumped to a new
version, and also when a tag is supplied to a manual dispatch so a failed
upload can be retried; a tag push that merely republishes skips PPA to avoid a
duplicate Launchpad source upload. Each series upload reuses one deterministic
orig tarball (`--mtime` normalized) because Launchpad stores it once per PPA
across series; a mismatched copy is rejected later by Launchpad. Already
published series are skipped before `dput`, so retrying a partially failed
upload is safe. After each upload the PPA job polls the uncached Launchpad
API for that series and fails if the source package is not accepted within 300
seconds, so a cached empty response or a silently rejected series cannot report
success. Transient Launchpad FTP errors are retried up to three times, 10
seconds apart, with `dput -f` on retries; a skipped or already accepted upload
is handled by the same retry path. With no secrets configured, a release still
completes: artifacts stay unsigned, and every gated step or job posts a notice
and skips.

## Verifying releases

Release artifacts are signed when the release workflow's
`RELEASE_GPG_PRIVATE_KEY` secret is configured; without it they publish
unsigned and the workflow posts a notice. The signed release used in this
verification example, `v0.1.40`, includes `.sha256` checksums and `.asc`
signatures for the source archive and the `.deb` on its GitHub release. Mirroring, AUR publication, and PPA
upload are credential-gated in the same way (see the secrets table above).

The release signing key is:

- Fingerprint: `09787C9C541B19343E755986B60EDCF3B17F5A4F`
- Key ID: `B60EDCF3B17F5A4F`
- UID: `Fardad Hamvar <fardad.hamvar.dev@gmail.com>`
- Keyserver: `keyserver.ubuntu.com`

Import it and confirm the fingerprint before trusting a signature:

```sh
gpg --keyserver keyserver.ubuntu.com --recv-keys 09787C9C541B19343E755986B60EDCF3B17F5A4F
gpg --fingerprint B60EDCF3B17F5A4F
```

Verify the `v0.1.40` source archive, checksum, and signatures:

```sh
base=https://github.com/GFardad/my-perfect-zsh/releases/download/v0.1.40
for f in my-perfect-zsh-v0.1.40.tar.gz my-perfect-zsh-v0.1.40.tar.gz.sha256 \
         my-perfect-zsh-v0.1.40.tar.gz.asc my-perfect-zsh-v0.1.40.tar.gz.sha256.asc; do
  curl -fsSLO "$base/$f"
done
sha256sum -c my-perfect-zsh-v0.1.40.tar.gz.sha256
gpg --verify my-perfect-zsh-v0.1.40.tar.gz.sha256.asc my-perfect-zsh-v0.1.40.tar.gz.sha256
gpg --verify my-perfect-zsh-v0.1.40.tar.gz.asc my-perfect-zsh-v0.1.40.tar.gz
```

The same pattern verifies the Debian package
(`my-perfect-zsh_0.1.40-1_all.deb` with `.sha256` and `.asc` siblings). An
`OK` from `sha256sum -c` plus a good signature from the fingerprint above
confirms both integrity and origin.

## Distribution packages

Release tags publish a Debian package on the GitHub release, publish Ubuntu
source packages for `noble` (24.04), `resolute` (26.04), and `stonking` (26.10)
to `ppa:gfardad/my-perfect-zsh`, publish the AUR package `my-perfect-zsh`, and
mirror the repository when configured. All packages install a bootstrap
command rather than the configuration itself: `my-perfect-zsh` clones the
matching tagged release into
`${XDG_DATA_HOME:-~/.local/share}/my-perfect-zsh` and runs its installer. The
checkout stays user-owned, so `mpz update`, restore points, and the installer
keep working. PPA source packages use per-series `-1ppa1~<series>` revisions,
which sort after the matching GitHub `.deb` (`-1`) so `apt upgrade` moves a
manually installed `.deb` onto PPA updates.

```sh
# Arch Linux (AUR)
yay -S my-perfect-zsh
my-perfect-zsh
exec zsh

# Ubuntu PPA (noble/24.04, resolute/26.04, stonking/26.10)
sudo add-apt-repository ppa:gfardad/my-perfect-zsh
sudo apt update
sudo apt install my-perfect-zsh
my-perfect-zsh
exec zsh
```

Ubuntu 24.04 (`noble`) does not package `atuin`. Install optional tools with
`sudo apt install zoxide fzf`; install Atuin from
[upstream GitHub releases](https://github.com/atuinsh/atuin/releases) (tested
18.24.8) and place the binary on `PATH`, or skip it. Without Atuin, My Perfect
ZSH disables Atuin integrations cleanly and keeps its fzf history fallback. When the installer attempts system
package installation, it accepts distro-provided Atuin, zoxide, and fzf versions
through `--allow-version-drift`; `mpz check` and `scripts/install --check`
remain strict against `deps.lock`.

### NixOS quick start

```sh
nix run github:GFardad/my-perfect-zsh -- --no-system-deps
exec zsh
```

Pass installer options after `--`. The flake packages the same bootstrap
launcher with Bash, coreutils, Git, and Zsh on its runtime PATH. The installer
has no NixOS package-manager backend and does not manage system packages, so
`--no-system-deps` skips that step. Install Zsh, Git, and optional tools
through your NixOS configuration, for example:

```nix
environment.systemPackages = with pkgs; [
  zsh git atuin zoxide fzf bat eza fd ripgrep
];
```

Set your user's login shell to Zsh (`users.users.<name>.shell = pkgs.zsh;`) if
it is not already. Nixpkgs versions of Atuin, zoxide, and fzf may differ from
`deps.lock`; pass `--allow-version-drift` to accept them or install the tested
versions. `mpz check` stays strict.

The flake outputs evaluate under `nix flake check --no-build
--no-write-lock-file` on Nix 2.36.1 for `x86_64-linux` and `aarch64-linux`
(verified with `--all-systems`). CI also runs real NixOS container smoke tests
on `x86_64` and `aarch64` runners with digest-pinned
`nixos/nix:2.36.1`: they evaluate the flake, perform a full
`nix build .#default`, check the packaged launcher version, and run the
installer dry-run in a clean NixOS home with `--no-system-deps --no-vendor`.

Maintainer packaging commands:

```sh
packaging/debian/build              # build dist/my-perfect-zsh_<version>-1_all.deb
packaging/debian/ppa                # build/upload the Ubuntu source package (PPA_DISTRIBUTION, default noble)
packaging/aur-prepare               # refresh packaging/aur from the launcher
(cd packaging/aur && makepkg -f)    # build the Arch package
nix build .#default                 # build the Nix package
```

## Development

```sh
./tests/run                 # syntax, lint, smoke, PTY, and performance checks
./tests/run --no-perf       # skip the benchmark
./scripts/check-syntax.sh   # zsh -n for every runtime file
./scripts/install --check   # verify vendor commits and tool versions
./benchmarks/startup-comparison.zsh 30  # compare Zsh setup startup times
nix build .#default         # build the Nix package
```

The test suite proves startup silence, no forbidden startup processes, reserved
key ownership in all supported keymaps, optional-tool fallback, retryable lazy
parent-shell initialization, leading-whitespace and multiline history privacy,
installer validation and rollback, wizard validation, preview isolation, and
PTY-backed ZLE dispatch behavior.

## Rollback

```sh
./scripts/uninstall     # restore the startup files this repository replaced
mpz restore latest      # roll back to the newest restore point
```

Rollback restores the most recent backup of `~/.zshrc` and `~/.zshenv`,
preserving vendor checkouts, local configuration, Atuin data, and imported
history. Backup paths are recorded separately, so repeated installations do not
overwrite earlier rollback points. The audit also kept a timestamped copy of the
original live configuration.

`scripts/uninstall` also removes the `~/.local/bin/mpz` link, because the
command belongs to this repository. Restore points are left in place.

## Badge

Using My Perfect ZSH in your dotfiles or terminal setup? Add the badge:

```md
[![Built with My Perfect ZSH](https://gfardad.github.io/my-perfect-zsh/assets/badge.svg)](https://gfardad.github.io/my-perfect-zsh/)
```

## WSL2

My Perfect ZSH runs inside a WSL2 distribution such as Ubuntu or Debian like a
regular Linux system. Clone and install it from inside the distribution so the
files live on the Linux filesystem rather than a mounted Windows drive:

```sh
sudo apt update
sudo apt install zsh git curl
git clone https://github.com/GFardad/my-perfect-zsh.git ~/my-perfect-zsh
cd ~/my-perfect-zsh
./scripts/installer --dry-run --yes
./scripts/installer
exec zsh
```

WSL2 is not covered by CI and is best-effort; run the `--dry-run` preview first.
For the smoothest startup, keep the repository and your home directory under
the WSL2 filesystem (for example `~/my-perfect-zsh`) instead of under
`/mnt/c`, where file access is slower and Unix file permissions and line
endings can cause surprises.

Terminal key handling and clipboard integration still depend on the terminal
host. Windows Terminal is a common choice, but `Ctrl-Shift` chords may be
intercepted; test the bindings under
[Word motion and clipboard](#word-motion-and-clipboard) and use
`MPZ_COPY_KEYS`/`MPZ_PASTE_KEYS` overrides if needed. When WSL interop provides
both `clip.exe` and `powershell.exe` (or `pwsh.exe`), copy and paste use the
Windows clipboard automatically; if those commands are unavailable, copy can
fall back to OSC 52 only when the host terminal supports it, and paste has no
fallback. The WSL clipboard backend is covered by shimmed shell and PTY tests,
while a real WSL2 environment is not part of CI.

If Windows programs are slow to start from the shell, or if startup feels
sluggish, check whether the WSL2 `PATH` includes a large number of Windows
directories. Trimming that list, or keeping the shell work inside the Linux
filesystem, usually helps.

## License

MIT. Vendored dependencies are installed separately and retain their own
licenses.
