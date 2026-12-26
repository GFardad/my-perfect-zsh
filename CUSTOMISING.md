# Customising your shell

Small, reversible changes are easier to keep than a large rewrite of your setup.

## Change one thing at a time

Add one alias, module, or prompt change, then open a fresh shell and use it for a while. If startup slows down or a command behaves oddly, you will know which change to revisit.

## Keep personal settings separate

Put machine specific paths, work aliases, and secrets outside version control. Shared configuration should work on a clean machine without private values.

## Measure before optimising

Use the benchmarks in this repository before and after a change. A prompt that feels slow may be waiting on a network call or a large repository rather than on the shell itself.

## Back up first

Copy your current `.zshrc` and `.zshenv` before trying a new setup, so you can return to a known good shell in seconds.
