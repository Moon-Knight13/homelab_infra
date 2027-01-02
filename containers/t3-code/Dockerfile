# T3 Code Server — containerized deployment for always-on homelab host.
# Runs t3 serve (no systemd). Coolify or plain Docker manages lifecycle.
#
# Build:  docker build -t t3-code .
# Test:   docker compose up
# Deploy: Coolify Git deploy, build path containers/t3-code/

ARG T3_CHANNEL=nightly

# --- Build stage: compile node-pty native addon against target Node ---
FROM node:22-bookworm-slim AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 make g++ && \
    rm -rf /var/lib/apt/lists/*

RUN npm install -g --ignore-scripts @anthropic-ai/claude-code && \
    cd /usr/local/lib/node_modules/@anthropic-ai/claude-code && \
    npm rebuild

# --- Runtime ---
FROM node:22-bookworm-slim

ARG T3_CHANNEL=nightly

LABEL org.opencontainers.image.title="T3 Code Server" \
      org.opencontainers.image.description="Containerized T3 Code for homelab deployment" \
      org.opencontainers.image.source="https://github.com/Moon-Knight13/homelab_infra"

# System packages: T3 runtime + MCP server dependencies + agent tools
RUN apt-get update && apt-get install -y --no-install-recommends \
        age \
        ca-certificates \
        curl \
        fd-find \
        git \
        gnupg \
        htop \
        jq \
        less \
        openssh-client \
        pipx \
        procps \
        python3 \
        python3-pip \
        python3-venv \
        ripgrep \
        rsync \
        tini \
        unzip \
        vim-tiny \
    && rm -rf /var/lib/apt/lists/*

# Headless Chromium for T3 built-in browser and web research.
RUN apt-get update && apt-get install -y --no-install-recommends \
        chromium \
        fonts-liberation \
        fonts-noto-color-emoji \
        libasound2 \
        libnss3 \
        libxss1 \
    && rm -rf /var/lib/apt/lists/*

# gh CLI (PR review bot, issue management)
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        | gpg --dearmor -o /usr/share/keyrings/githubcli-archive-keyring.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list && \
    apt-get update && apt-get install -y --no-install-recommends gh && \
    rm -rf /var/lib/apt/lists/*

# yq (YAML parser for workspace-init.sh)
RUN curl -fsSL "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64" \
        -o /usr/local/bin/yq && chmod +x /usr/local/bin/yq

# gitleaks (secret scanning — harness hooks depend on this)
RUN GITLEAKS_VERSION=$(curl -fsSL https://api.github.com/repos/gitleaks/gitleaks/releases/latest | jq -r .tag_name) && \
    curl -fsSL "https://github.com/gitleaks/gitleaks/releases/download/${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION#v}_linux_x64.tar.gz" \
        | tar xz -C /usr/local/bin gitleaks

# Claude Code CLI (T3 spawns this for each agent thread)
COPY --from=build /usr/local/lib/node_modules/@anthropic-ai /usr/local/lib/node_modules/@anthropic-ai
COPY --from=build /usr/local/bin/claude /usr/local/bin/claude

# gosu for dropping privileges in entrypoint
RUN apt-get update && apt-get install -y --no-install-recommends gosu && rm -rf /var/lib/apt/lists/*

# Non-root service user — reuse node image's UID 1000, rename for clarity
RUN usermod -l t3code -d /home/t3code -m node && \
    groupmod -n t3code node

# Build steps run as t3code; entrypoint starts as root then drops
USER t3code
WORKDIR /home/t3code

# T3 Code CLI — channel controlled by build arg (stable or nightly)
RUN curl -fsSL https://t3.codes/install.sh | T3_CHANNEL=${T3_CHANNEL} sh

ENV PATH="/home/t3code/.local/bin:${PATH}" \
    T3CODE_HOST=0.0.0.0 \
    T3CODE_PORT=3773 \
    T3CODE_SERVER_BROWSER_SANDBOX=0 \
    MALLOC_ARENA_MAX=2 \
    NODE_OPTIONS="--max-old-space-size=4096"

# pipx tools: uv (for uvx MCP servers), ansible, sops
ENV PIPX_HOME="/home/t3code/.local/pipx" \
    PIPX_BIN_DIR="/home/t3code/.local/bin"

RUN pipx install uv && \
    pipx install --include-deps ansible && \
    pipx install sops

EXPOSE 3773

# Switch back to root for entrypoint (it drops to t3code via gosu)
# nosemgrep: dockerfile.security.last-user-is-root.last-user-is-root -- gosu drops to t3code at runtime
USER root
COPY --chown=t3code:t3code settings-seed.json /home/t3code/settings-seed.json
COPY --chown=t3code:t3code workspace.yml /home/t3code/workspace.yml
COPY --chown=t3code:t3code workspace-init.sh /home/t3code/workspace-init.sh
COPY --chown=t3code:t3code entrypoint.sh /home/t3code/entrypoint.sh
RUN chmod +x /home/t3code/entrypoint.sh /home/t3code/workspace-init.sh

ENTRYPOINT ["tini", "--"]
CMD ["/home/t3code/entrypoint.sh"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -fsS http://127.0.0.1:3773/.well-known/t3/environment || exit 1
