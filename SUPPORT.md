# Support

This guide explains how to get help with my-perfect-zsh, answers common questions, and lists safe first checks when startup, completion, or installation behaves unexpectedly.

## Getting support

Check the README and the documentation in `docs`, including the FAQ, before opening an issue. Search existing issues for the same symptom.

For a bug report, include your operating system and version, Zsh version, terminal, installation method, and the output of `mpz status` with private paths or hostnames removed. Add the exact error text and the smallest steps that reproduce the problem. Never paste tokens, passwords, private keys, or full environment dumps.

For security concerns, follow SECURITY.md.

## FAQ

### Is startup really offline?

The project is designed for fast, private, reversible startup with pinned modules and zero network calls at startup. Updates are explicit rather than automatic.

### How can I preview installation changes?

Run `./install.sh --dry-run` first. Review the planned changes before running `./install.sh`.

### How do I undo an installation?

Use the rollback steps in the README. The installer is designed to be reversible, so check `mpz status` before and after rollback to confirm the state.

### Why does Tab behave in two stages?

The smart two-stage Tab completion is intentional. It is meant to keep common completion fast while still exposing deeper choices when needed.

### Which platforms are supported?

The project is Linux-first. Other platforms may work, but include platform details in reports so maintainers can judge whether the issue is supported.

## Troubleshooting

### Shell startup feels slow

1. Run `mpz status` and note enabled modules.
2. Start a clean Zsh session to compare behaviour.
3. Disable recent local customisations one at a time.
4. Check for slow filesystem, network home directory, or prompt commands outside this project.

### Completion is missing or wrong

Confirm the command is installed, restart the shell, and test in a clean session. Note whether the problem affects all commands or only one tool, and include the exact text typed before pressing Tab.

### Installation stops or reports a conflict

Run `./install.sh --dry-run`, read the first error, and check file permissions in your home directory. Do not delete existing Zsh configuration until you have a backup.

### A module fails to load

Check `mpz status`, confirm the module is pinned as expected, and try disabling that module to isolate the failure. Include the module name and error text in the issue.

### Rollback does not restore the previous setup

Stop making further configuration changes, save the current `mpz status` output, and report which rollback step failed. Mention any manual edits made after installation.
