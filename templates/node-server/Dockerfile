# syntax=docker/dockerfile:1.29

# Both stages use one base image, pinned by exact version and digest so that a
# rebuild gets the same Node.js and Alpine. To update it, pick the new tag,
# read its digest with `docker buildx imagetools inspect node:<tag>`, and
# change both FROM lines.

# ---- Build stage ----
FROM node:22.24.0-alpine3.25@sha256:83d923b3c7447fd998cbada9d918d67f64efc7375a104f4ce681f0e8cd496400 AS build

WORKDIR /app

# Copy dependency manifests first for better layer caching.
# pnpm-workspace.yaml lists the dependencies allowed to run install scripts
# (esbuild); without it current pnpm refuses to install. The * keeps this line
# valid for a project that has no such file.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml* ./

# Install the pnpm that package.json names in "packageManager": the version
# that wrote pnpm-lock.yaml. Do not use pnpm@latest here. A newer pnpm can
# refuse a lockfile an older one wrote, for example by rejecting any package
# published less than a day ago (the minimumReleaseAge setting), and the build
# would then fail on the day a dependency ships a release.
RUN corepack enable && corepack install

RUN pnpm install --frozen-lockfile

# Copy source code
COPY tsconfig.json tsconfig.base.json drizzle.config.ts ./
COPY src/ ./src/

# git does not keep empty directories, so a clean clone has no migrations
# directory until the first migration is generated. The production stage
# copies it, so make sure it exists.
RUN mkdir -p src/db/migrations

# Build the application
RUN pnpm run build

# Prune dev dependencies
RUN pnpm prune --prod

# ---- Production stage ----
FROM node:22.24.0-alpine3.25@sha256:83d923b3c7447fd998cbada9d918d67f64efc7375a104f4ce681f0e8cd496400 AS production

# Security: run as non-root user
RUN addgroup --system --gid 1001 appgroup &&     adduser --system --uid 1001 --ingroup appgroup appuser

WORKDIR /app

# Copy built artifacts and production dependencies
COPY --from=build --chown=appuser:appgroup /app/dist ./dist
COPY --from=build --chown=appuser:appgroup /app/node_modules ./node_modules
COPY --from=build --chown=appuser:appgroup /app/package.json ./
COPY --from=build --chown=appuser:appgroup /app/drizzle.config.ts ./

# Copy migrations (an empty directory until the first one is generated)
COPY --from=build --chown=appuser:appgroup /app/src/db/migrations ./src/db/migrations

USER appuser

EXPOSE 3000

ENV NODE_ENV=production
ENV PORT=3000

# Health check
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3   CMD wget --no-verbose --tries=1 --spider http://localhost:3000/health || exit 1

CMD ["node", "dist/index.js"]
