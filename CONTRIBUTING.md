# Contributing to My Perfect ZSH

Thanks for helping improve My Perfect ZSH. Bug reports, focused pull requests,
and well-described feature proposals are welcome.

## Ways to contribute

- **Questions and ideas:** use [GitHub Discussions](https://github.com/GFardad/my-perfect-zsh/discussions).
- **Bug reports:** open an issue with the reproduction steps, distribution,
  terminal, Zsh version, and the output of `mpz status` where relevant. Remove
  secrets, tokens, private paths, and history contents before posting.
- **Security issues:** follow [SECURITY.md](SECURITY.md) instead of opening a
  public issue.
- **Pull requests:** keep each change focused, explain the behavior it changes,
  and include verification output in the PR description.

## Design principles

Changes should preserve the project's core invariants:

- **One owner per reserved key.** `modules/keys.zsh` is the final enforcement
  point for keys it owns. New bindings must be documented and tested in the
  supported keymaps.
- **Quiet startup.** No startup animation, no startup network calls, no
  downloaded shell code evaluation, and no background gitstatus daemon.
- **Pinned dependencies.** Runtime dependency commits live in `deps.lock`.
  Optional tools stay lazy and must remain safe to invoke when absent.
- **Privacy by default.** Keep Atuin automatic sync and update checks off,
  exclude leading-whitespace commands from Zsh and Atuin history, and keep
  `compaudit` enabled.
- **Reversible changes.** Installer and configuration changes must back up or
  snapshot what they replace. Restore operations must validate their manifest
  and stay inside `$HOME` and the configured XDG directories.
- **Local policy stays local.** Personal aliases, paths, IDE launchers, VPN
  configuration, and tool initialization belong in
  `~/.config/my-perfect-zsh/local.zsh` or `local.d/`, not in the published core.

## Development

Requirements: Linux, Zsh 5.8 or newer, and Git. Some checks also use
`shellcheck`, `ruff`, and `pyright` when installed.

```sh
./scripts/lint              # syntax and static checks
./tests/run --no-perf       # full suite without the benchmark
./tests/run                 # full suite including performance checks
./packaging/version check   # packaging/AUR version and checksum consistency
```

Useful targeted commands:

```sh
./scripts/check-syntax.sh
(cd packaging/aur && makepkg -f)
./scripts/install --check
```

## Code and documentation style

- Shell scripts use `set -euo pipefail`, explicit quoting, and `[[ ... ]]`
  tests. Avoid evaluating downloaded content or adding hidden background work.
- Keep the module list in `.zshrc` explicit. A module should own one concern
  and leave implementation details out of the entry point.
- Add or update tests for behavior changes, especially installer rollback,
  wizard validation, ZLE key dispatch, history privacy, and startup silence.
- Update README or design notes when user-visible behavior, requirements,
  packaging, or performance numbers change.
- Never commit secrets, private history, or machine-specific configuration.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make the focused change and run the relevant checks.
3. Open a pull request describing the problem, the change, and the verification
   performed. Link the related issue or Discussion when one exists.

Maintainers review for correctness, the design principles above, and test
coverage. By contributing, you agree that your contribution is licensed under
the repository's [MIT License](LICENSE). Participation in this project is
governed by the [Code of Conduct](CODE_OF_CONDUCT.md).
