FROM node:22-bookworm-slim

ENV NODE_ENV=production \
    PORT=3000 \
    COOKIE_SECURE=true

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev \
    && npm cache clean --force

COPY --chown=node:node src ./src
COPY --chown=node:node public ./public
COPY --chown=node:node scripts ./scripts
COPY --chown=node:node knexfile.js ./

RUN chmod +x scripts/download-geoip.sh

USER node

EXPOSE 3000

CMD ["sh", "scripts/download-geoip.sh"]
