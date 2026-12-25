## Summary

Describe the problem and the change in a few sentences. Link the related issue or Discussion when one exists.

## Verification

- [ ] `./scripts/lint`
- [ ] `./tests/run --no-perf` (or explain which targeted checks you ran)
- [ ] `./packaging/version check` (when packaging or AUR files changed)

## Checklist

- [ ] The change is focused and matches the project's design principles.
- [ ] I added or updated tests for behavior changes.
- [ ] I updated documentation for user-visible changes.
- [ ] I removed secrets, private history, and machine-specific config from the diff.
- [ ] Startup still makes no network calls and evaluates no downloaded shell code.
