# syntax=docker/dockerfile:1

ARG BASE=debian:trixie-slim
FROM ${BASE}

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
    zoxide \
    zsh \
    && curl -fsSL "https://github.com/atuinsh/atuin/releases/download/v18.24.8/atuin-x86_64-unknown-linux-musl.tar.gz" -o /tmp/atuin.tgz \
    && tar -xzf /tmp/atuin.tgz -C /tmp \
    && install -m755 /tmp/atuin-x86_64-unknown-linux-musl/atuin /usr/local/bin/atuin \
    && rm -rf /tmp/atuin.tgz /tmp/atuin-x86_64-unknown-linux-musl /var/lib/apt/lists/* \
    && useradd --create-home --shell /usr/bin/zsh demo

USER demo
WORKDIR /home/demo/my-perfect-zsh

COPY --chown=demo:demo . .

RUN ./scripts/install --allow-version-drift --no-link \
    && ./scripts/installer --yes --no-system-deps --no-vendor --migration replace

WORKDIR /home/demo
CMD ["/usr/bin/zsh", "-l"]
