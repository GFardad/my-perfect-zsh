FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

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
    && curl -fsSL "https://github.com/atuinsh/atuin/releases/download/v18.24.8/atuin-x86_64-unknown-linux-gnu.tar.gz" -o /tmp/atuin.tgz \
    && printf '%s  %s\n' '7433290f39b6c4fc9ec44f4fb0ebfbc5a574a81d4234b9a7d39741f24794edbd' /tmp/atuin.tgz | sha256sum -c - \
    && tar -xzf /tmp/atuin.tgz -C /tmp \
    && install -m755 /tmp/atuin-x86_64-unknown-linux-gnu/atuin /usr/local/bin/atuin \
    && rm -rf /tmp/atuin.tgz /tmp/atuin-x86_64-unknown-linux-gnu /var/lib/apt/lists/* \
    && useradd --create-home --shell /usr/bin/zsh vscode \
    && printf 'vscode ALL=(root) NOPASSWD:ALL\n' >/etc/sudoers.d/vscode \
    && chmod 0440 /etc/sudoers.d/vscode

USER vscode
