# Documentation style guide

This guide keeps my-perfect-zsh documentation clear across installation guides, startup and benchmark pages, configuration notes, and contributor material.

## Write for the reader

- State the operating system, distribution, and zsh version a guide covers.
- Explain shell terms such as prompt, completion, plugin, and startup file on first use.
- Warn readers before a step replaces `.zshrc`, `.zshenv`, or other configuration.
- Tell readers how to back up and restore their current shell setup.

## Structure an installation guide

1. List prerequisites and supported systems.
2. Give installation commands in order.
3. Show how to start a new shell and confirm the setup loaded.
4. Add checks for completion, prompt, and key bindings.
5. Explain how to undo the change.

## Commands and configuration

- Put commands, paths, aliases, functions, and variables in code formatting.
- Show expected output where it helps the reader confirm a step.
- Use placeholder user names and home directory paths in examples.
- Note when a command needs administrator access or changes the login shell.

## Benchmarks and comparisons

- State the hardware, operating system, shell version, and date for benchmark results.
- Describe the method well enough for another reader to repeat it.
- Separate measured results from opinions and recommendations.
- Update or date comparison pages when another framework changes.

## Review checklist

- Test installation steps in a clean environment where possible.
- Check links between the README, guides, and benchmark pages.
- Confirm that module and script names match `modules/`, `lib/`, and `scripts/`.
- Remove private paths, tokens, and machine specific settings from examples.
