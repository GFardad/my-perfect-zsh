# Design

## Goals

My Perfect ZSH optimizes for four properties in this order:

1. **Fast and quiet startup** — no animation, network request, or unbounded
   initializer during shell startup.
2. **Coherent interaction** — exactly one owner for completion, prompt, history,
   and every reserved key.
3. **Locality** — behavior and verification live in one module instead of being
   spread across a framework and arbitrary plugin order.
4. **Publishability** — the core contains portable policy; machine-specific
   behavior lives in ignored local configuration.

Starship, Oh My Zsh, zsh-autocomplete, and a second syntax highlighter are
intentionally absent. They overlap with interfaces this configuration already
owns.

The supported runtime and test target are Linux. The installer detects other
platforms only to fail with a clear unsupported-platform message; the shell code
and packaging helpers rely on Linux utilities.

## Deep modules

A module is useful here when its interface is small and its implementation
absorbs complexity. The explicit source list in `.zshrc` is the only startup
interface callers need to know.

| Module | Interface | Implementation hidden behind it |
|---|---|---|
| Bootstrap | Repository and XDG paths become available | PATH idempotence, secure directory creation, Atuin config selection |
| Options | Curated interactive behavior | Option conflicts and defaults |
| Local | Machine policy is loaded | Ordered files, quiet stdout, override capture and re-application |
| History | `HISTFILE`, bounded size, private policy | Duplicate and leading-space handling |
| Completion | Completion is initialized once | Styles, cache, fzf-tab order, deferred Bun |
| Navigation | `z`, `zi`, `Ctrl-T`, `Alt-C` | zoxide initialization, fzf fallback widgets |
| History UI | Atuin search and autosuggestions exist | Atuin flags, parent-shell hooks, local-history strategy |
| Prompt | One Powerlevel10k prompt exists | Theme ordering and network-free VCS fallback |
| Lazy tools | `fuck`, `extract`, `sysinfo` exist | Retryable parent-shell initialization |
| Keys | Reserved bindings are final | Widget detection and mode-specific fallback |
| Syntax | Highlighting is active last | Network-free theme cache preparation |
| Word motion | GUI-like word motion, shift-selection, clipboard copy/paste | Non-blank word bounds, lazy clipboard backend probe, multi-keymap bindings |

Each module fails closed when its optional dependency is absent. Missing tools
produce no startup diagnostics and do not leave partially initialized widgets.

## Startup sequence

### 1. Global RC gate

The user `.zshenv` disables Zsh's `GLOBAL_RCS` option for interactive shells.
This skips distribution-wide startup files such as `/etc/zsh/zshrc`, which in
the audit environment duplicated `compinit` and added roughly 70 ms.

User RC files remain enabled. Normal Zsh startup order and history persistence
remain intact. Noninteractive shells are unaffected.

### 2. Powerlevel10k instant prompt

The official P10k-generated snippet is the first executable block in `.zshrc`.
It sources only a local cache file and performs no network access.

### 3. Ordered modules

```text
bootstrap → options → local → history → completion → navigation
          → history UI → prompt → lazy tools → keys → syntax → word motion
```

Important ordering constraints:

- local configuration runs before integrations so it can adjust PATH and the
  Atuin configuration directory;
- core modules reset the parameters they own and then re-apply the machine-local
  declaration, so a local file wins over a core default without being sourced
  twice;
- `compinit` runs before fzf-tab and deferred Bun completion;
- fzf-tab runs before autosuggestions and highlighting;
- Atuin initializes in the parent shell before autosuggestions;
- the reserved-key table in `keys.zsh` is final for the widgets it owns;
  `syntax.zsh` and `word-motion.zsh` load later by design, so their widgets
  are not wrapped;
- fast-syntax-highlighting runs before `word-motion.zsh`, so its ZLE widget
  wrapping does not wrap the `mpz-*` editing and clipboard widgets.

## Completion

The completion module owns one real `compinit` invocation. `ZSH_DISABLE_COMPFIX`
is not used; `compinit -i` skips insecure `fpath` entries instead of prompting,
and `compaudit` remains the audit tool. The completion cache lives at
`$XDG_CACHE_HOME/zsh/zcompdump-$ZSH_VERSION`. Completion groups show descriptions
in fzf-tab, and the menu style is set to `no` so the picker sees the full candidate
list. fzf-tab presents candidates from command-specific Zsh completion definitions;
it cannot infer every option directly from an arbitrary executable. MPZ provides
completion for its own command tree, while tool-specific definitions may come
from the tool or the operating system.

Bun completion uses a deferred `_bun` function. The first request replaces the
stub in the parent shell with Bun's generated completion. A distribution's
autoload marker named `_bun` is replaced, while a real user-defined function is
preserved. If Bun is temporarily unavailable or fails to generate completion,
the stub remains installed so a later request can retry.

`Tab` is a two-stage smart-Tab widget in `modules/keys.zsh`: the first press
fills the newest prefix-matching history entry and places the cursor at the
end; the second restores the original buffer and cursor and invokes completion.
A file-count guard asks before listing more than `MPZ_TAB_FILE_LIMIT` files
(default `200`), and the same limit seeds `LISTMAX` and `list-prompt` for
native completion. In fast mode, `fzf-tab` loads lazily on the first completion
request; Tab is temporarily exposed as native completion during fzf-tab
initialization so fzf-tab cannot capture and recurse into the smart widget.

The `thefuck` wrapper follows the same rule: a failed first-use initialization
does not discard the wrapper, and a later invocation can retry in the parent
shell.

FZF's completion script is never sourced. Only its pinned `key-bindings.zsh` is
loaded, with `FZF_CTRL_R_COMMAND` empty so it cannot claim `Ctrl-R`.

## Key ownership

| Key | Owner | Enforcement |
|---|---|---|
| `Ctrl-R` | Atuin | Final emacs/vi-insert/vi-command binding; fzf fallback only without Atuin |
| `Ctrl-T` | fzf | Final file-widget binding; `undefined-key` without fzf |
| `Alt-C` | fzf | Final directory-widget binding; `undefined-key` without fzf |
| `Tab` | fzf-tab after history fill | Final binding; native `expand-or-complete` fallback after the history stage |
| `Up` | Native Zsh | Adjacent history entries in all three keymaps; Ctrl-R remains fuzzy search |
| `?` | Native insertion | `self-insert` in insert modes; no Atuin AI widget |
| `/` in vi command mode | Native vi search | `vi-history-search-backward` |
| `z` / `zi` | zoxide | No competing core alias |

The keys module is the enforcement point, not a convenience. Plugins may define
functions, but the final table decides which function a key invokes.

## Word motion, selection, and clipboard

`modules/word-motion.zsh` owns GUI-like line editing: non-blank word motion,
shift-selection (`Shift+Left/Right`, `Ctrl+Shift+Left/Right`), and clipboard
copy/paste (`mpz-copy-region` and `mpz-paste-clipboard`). It loads after
`modules/syntax.zsh` so its ZLE widgets stay unwrapped.

Clipboard bindings use terminal-forwarded chords (`Alt+Shift+C` / `Ctrl+Insert`
for copy; `Alt+Shift+V` / `Ctrl+Shift+Insert` / `Alt+Insert` for paste) across
`emacs`, `viins`, `vicmd`, and `main`. `Ctrl+Shift+C`, `Ctrl+Shift+V`, and
`Shift+Insert` are intentionally unbound by default because terminals such as
kitty consume them before they reach ZLE; users who remap their terminal can
choose their own sequences via `MPZ_COPY_KEYS` and `MPZ_PASTE_KEYS`, or disable
the feature via `MPZ_CLIPBOARD=0` or `MPZ_WORD_MOTION=0`.

Clipboard backend detection is deferred until first use and cached in memory so
shell startup pays zero subprocess cost. Precedence is:

1. `wl-copy` / `wl-paste` when `WAYLAND_DISPLAY` is set;
2. `xclip` (`-selection clipboard`) when `DISPLAY` is set;
3. terminal OSC 52 escape (`\e]52;c;<base64>\a` to `/dev/tty`, copy-only);
4. quiet no-op (`zle beep` when ZLE is active, buffer untouched).

Copy reads the region between `MARK` and `CURSOR` when `REGION_ACTIVE` is
non-zero and leaves the buffer, cursor, and selection untouched. Paste inserts
clipboard text literally at `CURSOR`, strips at most one trailing newline while
preserving interior newlines, and advances `CURSOR` to the end of the inserted
text. Clipboard content is never written to stdout or stderr.

## History and privacy

Zsh history is bounded to 50,000 entries, appended safely, duplicate-resistant,
and saved in `$XDG_STATE_HOME/zsh/history`. `HIST_IGNORE_SPACE` excludes
commands beginning with a space, and a `zshaddhistory` hook excludes every
logical entry whose first character is whitespace, including a tab. The hook
function is intentionally left defined after registration because Zsh invokes
hook functions by name.

Atuin uses the same policy through `history_filter = ["^\\s+"]`. Its preexec
hook receives the command only after Zsh strips leading whitespace, so this
runtime wraps the accept-line widget to record the raw privacy state and wraps
Atuin's preexec hook to skip a flagged command. The wrapper preserves the
original widget chain and resets after the command. Atuin defaults also disable
automatic sync and update checks while enabling secret filtering. Sync remains
an explicit user opt-in because command history is sensitive.

The legacy importer parses Zsh's backslash-continued physical lines as logical
records before applying the privacy rule. If the first character of a logical
record is whitespace, the complete record is excluded; otherwise all of its
continuation lines remain intact. The parser runs byte-oriented so malformed
legacy bytes are preserved without locale diagnostics. A state-directory marker
makes the import idempotent.

Leading-whitespace suppression does not prevent secrets from appearing in command
output, process arguments, logs, prompts, or transcripts.

## Security decisions

- Evaluate output only from locally installed binaries. Generated Atuin and
  worktrunk init output is cached in a private mode-700 XDG cache directory
  keyed by binary metadata; a changed binary or mismatched cache regenerates it.
- Never evaluate downloaded shell code during startup.
- Keep completion's security audit enabled.
- Do not weaken Go checksum verification or force a global direct proxy.
- Do not create an empty leading component in `PYTHONPATH`.
- Keep personal paths and tool initialization out of the runtime.
- Seed fast-syntax-highlighting's optional theme locally so its network
  fallback is unreachable.
- Disable Powerlevel10k's gitstatus daemon and auto-installer. Its native
  `vcs_info` fallback supplies VCS status without a runtime download.

## Failure modes

| Failure | Behavior |
|---|---|
| Vendor checkout missing | The related integration is skipped without diagnostics |
| Atuin missing | `Ctrl-R` uses fzf history, or is unbound if fzf is absent |
| fzf missing | `Ctrl-T` and `Alt-C` are unbound; `Tab` falls back to native completion |
| fzf-tab missing | Smart `Tab` keeps the history stage and falls back to native Zsh completion |
| Bun missing | Deferred completion stays absent; a transient failure remains retryable |
| thefuck missing | `fuck` returns 127 and remains retryable |
| P10k missing | No custom prompt is installed; the shell still starts |
| Unwritable XDG state or cache directory | Startup stays silent; history falls back to `/dev/null` and the optional syntax theme is disabled |
| Clipboard tool missing | Falls back from `wl-copy`/`wl-paste` to `xclip`, then OSC 52 (copy-only), then quiet no-op without modifying the buffer |
| Local file writes stdout | stdout is suppressed; stderr remains visible |

## Performance method

`tests/perf.zsh` creates isolated HOME and XDG directories, removes only the
completion cache for the cold sample, then measures warm login-interactive
shells with `EPOCHREALTIME`. It reports cold, p50, p95, and maximum values and
fails against these budgets:

| Measurement | Budget |
|---|---:|
| Cold startup | 300 ms |
| Warm p50 | 60 ms |
| Warm p95 | 80 ms |

A measurement is only evidence on a quiet machine. The benchmark reads
`/proc/loadavg` and the CPU count, refuses to report when the one-minute load
exceeds twice the cores, notes when it exceeds the cores, and always prints the
load that produced the numbers. `--ignore-load` forces a run. Each shell sample
is also bounded by `MPZ_PERF_TIMEOUT` seconds (default 10), so a wedged startup
fails the benchmark instead of hanging it.

A startup shim suite additionally proves that fetch, fastfetch, Bun, Python,
fzf, thefuck, curl, and wget are not executed during startup.

`MPZ_FAST_STARTUP=1` trades eager Atuin/autosuggestion initialization, syntax
highlighting, and worktrunk shell integration for a smaller startup path.
Completion is deferred to the first completion `Tab`; full mode remains the default.
`MPZ_STARTUP_FASTFETCH=1` adds a compact fastfetch block to that path; the full
fastfetch layout is not used because it exceeds the startup budget.

## Migration and rollback

The installer backs up both startup files before atomically replacing them with
symlinks. Backup paths are collision-proof and recorded separately, so repeated
installations preserve distinct rollback points. `scripts/uninstall` restores
the most recent recorded backup. Vendor data, Atuin's database, local policy,
and imported history are never deleted by rollback.

Atuin privacy settings are rewritten in an isolated directory and parsed by the
installed Atuin binary before an atomic replacement. A failed candidate leaves
the active configuration byte-for-byte unchanged. Existing filter arrays and
configuration comments are preserved while the exact `^\s+` filter is enforced.

Legacy Zsh history is appended once. A marker in the state directory prevents
repeated concatenation.

## Configuration wizard

`scripts/wizard` edits machine-local policy only. It writes one managed file,
`<config dir>/local.d/50-wizard.zsh`, and never changes published core files or
startup files. Preview is the default; `--apply` is required before anything is
written, so every change is reviewed before it lands.

Managed fields cover the Zsh history parameters and history file (`HISTSIZE`,
`SAVEHIST`, `HISTFILE`), the autosuggestion highlight style, the word-motion and
clipboard knobs, Powerlevel10k settings, and Atuin settings. The field registry
in `scripts/wizard` is the source of truth for the exact fields and accepted
values.

Every value is validated before any write, with the registry defining each
field's domain: for example, a history size must be a positive integer inside a
fixed bound, a highlight style must be a literal that stays safe inside the
generated double quotes, and prompt elements must be Powerlevel10k names.

The proposed file is staged and validated in an isolated Zsh before publication.
Sourcing must be silent, and the real runtime must start from an isolated HOME
and XDG tree with every managed value still in place. A candidate that fails
either check leaves the active file untouched. An existing managed file is
copied to a timestamped backup before replacement, and the write itself is
atomic, so an interrupted run cannot leave a partial file.

The generated file is deterministic: fixed header, fixed field order, no
timestamps. Applying the same settings twice writes nothing the second time, so
a preview is a byte-exact statement of what `--apply` will do.

`--tui` opens an interactive menu over the same settings. It reads one keypress
at a time on a terminal and one key per line when piped, so a scripted session
and the automated tests drive the same interface. Every setting is described in
the menu and in the help text from one registry, so the two surfaces cannot
drift apart, and a write is confirmed before it happens. Nothing in the wizard
runs at startup.

## Evolution rules

1. Add behavior to the module that owns it, not to `.zshrc`.
2. Keep one implementation behind each interface; avoid wrappers that only
   forward calls.
3. Add or update the exact commit in `deps.lock` deliberately.
4. Add a smoke assertion through the same interface users cross.
5. Preserve key ownership and the no-network startup guarantee.
6. Measure before and after with `scripts/benchmark.sh`.
