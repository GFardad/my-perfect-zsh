FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TERM=xterm-256color

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    fzf \
    git \
    sudo \
    zoxide \
    zsh \
    && curl -fsSL "https://github.com/atuinsh/atuin/releases/download/v18.24.8/atuin-x86_64-unknown-linux-musl.tar.gz" -o /tmp/atuin.tgz \
    && tar -xzf /tmp/atuin.tgz -C /tmp \
    && install -m755 /tmp/atuin-x86_64-unknown-linux-musl/atuin /usr/local/bin/atuin \
    && rm -rf /tmp/atuin.tgz /tmp/atuin-x86_64-unknown-linux-musl /var/lib/apt/lists/* \
    && useradd --create-home --shell /usr/bin/zsh vscode \
    && printf 'vscode ALL=(root) NOPASSWD:ALL\n' >/etc/sudoers.d/vscode \
    && chmod 0440 /etc/sudoers.d/vscode

USER vscode
