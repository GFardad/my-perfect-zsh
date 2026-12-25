# Security Policy

## Supported versions

Security fixes are applied to the latest tagged release on the `main` branch.
Please reproduce issues on the latest release before reporting.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting:

**https://github.com/GFardad/my-perfect-zsh/security/advisories/new**

Do not open a public issue, Discussion, or pull request for a suspected
vulnerability. Do not include active secrets, tokens, cookies, private keys, or
private shell history in a report; redact them and describe the sensitive value
instead.

Helpful reports include:

- affected version or commit;
- distribution, terminal, and Zsh version;
- reproduction steps or a minimal proof of concept;
- impact and any conditions required to trigger it;
- suggested fix if you have one.

You can expect a best-effort acknowledgment within 5 business days and
coordination on remediation and disclosure before details are published.

## Scope

In scope:

- startup evaluating downloaded or untrusted shell code;
- network access or unexpected background processes during startup;
- installer or restore operations writing outside `$HOME` and configured XDG
  directories, or overwriting backups/restore points unexpectedly;
- privacy-default bypasses that expose leading-whitespace commands in Zsh or
  Atuin history;
- checksum, pinning, or release-signing failures in the packaging pipeline.

Out of scope:

- vulnerabilities in third-party dependencies or upstream tools (report those
  upstream, and tell us if the pinned version is affected);
- intentionally running untrusted commands or sourcing untrusted local files;
- the documented limitation that leading-whitespace filtering cannot protect
  command output, process arguments, logs, prompts, or terminal transcripts.
