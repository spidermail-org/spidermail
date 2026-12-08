# Same shape as macroom's image: node:22-alpine, multi-stage, Next's standalone output.
#
# NEXT_PUBLIC_* values are inlined by `next build`, so they arrive as build arguments. The site
# URL is required: without it, Open Graph links and the sitemap point at localhost.
FROM node:22-alpine AS base
ENV NEXT_TELEMETRY_DISABLED=1

FROM base AS builder
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
ARG NEXT_PUBLIC_SITE_URL
ARG NEXT_PUBLIC_SOURCE_URL
ARG NEXT_PUBLIC_CONTACT_EMAIL
ARG NEXT_PUBLIC_LEGAL_NAME
ARG NEXT_PUBLIC_DOWNLOADS_OPEN
RUN test -n "$NEXT_PUBLIC_SITE_URL" || (echo "NEXT_PUBLIC_SITE_URL is required" && exit 1)
ENV NEXT_PUBLIC_SITE_URL=$NEXT_PUBLIC_SITE_URL \
    NEXT_PUBLIC_SOURCE_URL=$NEXT_PUBLIC_SOURCE_URL \
    NEXT_PUBLIC_CONTACT_EMAIL=$NEXT_PUBLIC_CONTACT_EMAIL \
    NEXT_PUBLIC_LEGAL_NAME=$NEXT_PUBLIC_LEGAL_NAME \
    NEXT_PUBLIC_DOWNLOADS_OPEN=$NEXT_PUBLIC_DOWNLOADS_OPEN
RUN npm run build

FROM base AS runtime
# HOSTNAME: Next's standalone server binds to it. Docker sets it to the container ID, which
# resolves to one interface only; the health check below asks 127.0.0.1.
ENV NODE_ENV=production HOSTNAME=0.0.0.0
WORKDIR /app
COPY --from=builder --chown=node:node /app/.next/standalone ./
COPY --from=builder --chown=node:node /app/.next/static ./.next/static
COPY --from=builder --chown=node:node /app/public ./public
# Where lib/sales.ts keeps the count of licences sold; a named volume is mounted here.
RUN mkdir -p /data && chown node:node /data
VOLUME /data
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/api/health || exit 1
CMD ["node", "server.js"]
