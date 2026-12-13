# Upstream Kiro Crew image plus the shared libraries Chromium needs.
# Kiro Crew downloads its own Chromium at runtime into the data home, but the
# upstream image (Debian 13) lacks the system libraries it links against.
ARG BASE=ghcr.io/kirodotdev/kirocrew@sha256:92d83f74263d1ccec7d7eb4742920c60654c5ba1bf46fee8a01f75d61aaacabc
FROM ${BASE}
USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libglib2.0-0t64 libnss3 libnspr4 libatk1.0-0t64 libatk-bridge2.0-0t64 \
      libcups2t64 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxfixes3 \
      libxrandr2 libgbm1 libpango-1.0-0 libcairo2 libasound2t64 libdbus-1-3 \
      libx11-6 libxcb1 libxext6 libexpat1 libfontconfig1 fonts-liberation \
 && rm -rf /var/lib/apt/lists/*
USER 1000:1000
