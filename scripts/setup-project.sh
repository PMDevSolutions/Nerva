#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# setup-project.sh - Initialize a new Nerva API project
# Usage: ./scripts/setup-project.sh <project-name> [--cloudflare|--node|--lambda|--railway|--fly] [--multi-tenant] [--dry-run]
# ============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC} $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
step()    { echo -e "${CYAN}[STEP]${NC} $*"; }
dryrun()  { echo -e "${YELLOW}[DRY RUN]${NC} $*"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TEMPLATES_DIR="$PROJECT_ROOT/templates"

if [[ $# -lt 1 ]]; then
  error "Missing project name."
  echo "Usage: $0 <project-name> [--cloudflare|--node|--lambda|--railway|--fly] [--multi-tenant] [--dry-run]"
  echo "  <project-name>  Lower-case letters, digits, hyphens, underscores and dots (for example my-api)"
  echo "  --cloudflare    Set up for Cloudflare Workers deployment"
  echo "  --node          Set up for Node.js / Docker deployment (default)"
  echo "  --lambda        Set up for AWS Lambda deployment (SAM + API Gateway HTTP API)"
  echo "  --railway       Set up for Railway deployment (Docker build + managed PostgreSQL)"
  echo "  --fly           Set up for Fly.io deployment (Docker build + Fly Machines + managed PostgreSQL)"
  echo "  --multi-tenant  Add multi-tenant SaaS scaffolding (tenant resolution, scoped queries, RLS)"
  echo "  --dry-run       Preview what would be created without making changes"
  exit 1
fi

PROJECT_NAME="$1"
shift

# The name becomes a directory, the package name and part of container names.
# Refuse anything that is not a plain lower-case name before creating a thing:
# a quoted "demo --railway" used to become a directory with a space in it, and
# a flag given first (--dry-run) used to be taken as the name.
if [[ ! "$PROJECT_NAME" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
  error "Invalid project name: $PROJECT_NAME"
  echo "Use lower-case letters, digits, hyphens, underscores and dots, starting with a letter or a digit. Example: my-api" >&2
  echo "The name comes first, then the options: $0 my-api --node" >&2
  exit 1
fi

PLATFORM="node"
MULTI_TENANT=false
DRY_RUN=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cloudflare)   PLATFORM="cloudflare"; shift ;;
    --node)         PLATFORM="node"; shift ;;
    --lambda)       PLATFORM="lambda"; shift ;;
    --railway)      PLATFORM="railway"; shift ;;
    --fly)          PLATFORM="fly"; shift ;;
    --multi-tenant) MULTI_TENANT=true; shift ;;
    --dry-run)      DRY_RUN=true; shift ;;
    *)              error "Unknown option: $1"; exit 1 ;;
  esac
done

TARGET_DIR="$(pwd)/$PROJECT_NAME"
API_DIR="$TARGET_DIR/api"

# --- Dry-run wrapper functions ---

make_dirs() {
  if $DRY_RUN; then
    for dir in "$@"; do dryrun "Would create: $dir"; done
  else
    mkdir -p "$@"
  fi
}

copy_file() {
  if $DRY_RUN; then
    dryrun "Would copy: $1 → $2"
  else
    cp "$1" "$2"
  fi
}

# Reads heredoc content from stdin; writes it or prints what would be generated.
write_file() {
  local dest="$1"
  if $DRY_RUN; then
    dryrun "Would generate: $dest"
    cat > /dev/null
  else
    cat > "$dest"
  fi
}

# Reads heredoc content from stdin; appends it to an existing generated file.
append_file() {
  local dest="$1"
  if $DRY_RUN; then
    dryrun "Would append to: $dest"
    cat > /dev/null
  else
    cat >> "$dest"
  fi
}

run_cmd() {
  if $DRY_RUN; then
    dryrun "Would run: $*"
  else
    "$@"
  fi
}

# --- Pre-flight checks ---

if ! $DRY_RUN && [[ -d "$TARGET_DIR" ]]; then
  error "Directory already exists: $TARGET_DIR"
  exit 1
fi

if ! command -v pnpm &>/dev/null; then
  if $DRY_RUN; then
    warn "pnpm is not installed. Install: corepack enable && corepack prepare pnpm@latest --activate"
  else
    error "pnpm is not installed. Install: corepack enable && corepack prepare pnpm@latest --activate"
    exit 1
  fi
fi

if $DRY_RUN; then
  echo ""
  info "Dry-run preview for project: ${CYAN}$PROJECT_NAME${NC} (platform: $PLATFORM)"
  echo ""
fi

info "Creating Nerva project: ${CYAN}$PROJECT_NAME${NC} (platform: $PLATFORM)"

step "Creating directory structure..."
make_dirs "$TARGET_DIR/api/src"/{routes,db/migrations,middleware,lib,types}
make_dirs "$TARGET_DIR/api/tests"/{unit,integration,load,fixtures}
make_dirs "$TARGET_DIR/api/scripts"
make_dirs "$TARGET_DIR/.github/workflows"
make_dirs "$TARGET_DIR/docs"
success "Directory structure created."

step "Copying shared configuration templates..."
# TypeScript 6 no longer auto-includes node_modules/@types/*, so each target
# gets a tsconfig.json that opts into its globals via "types" on top of the
# shared base. templates/snippets/tsconfig.*.json extend the same per-target
# files, so the typecheck-templates CI job checks exactly what ships here.
copy_file "$TEMPLATES_DIR/shared/tsconfig.base.json" "$API_DIR/tsconfig.base.json"
if [[ "$PLATFORM" == "cloudflare" ]]; then
  copy_file "$TEMPLATES_DIR/shared/tsconfig.cloudflare.json" "$API_DIR/tsconfig.json"
else
  copy_file "$TEMPLATES_DIR/shared/tsconfig.node.json"       "$API_DIR/tsconfig.json"
fi
copy_file "$TEMPLATES_DIR/shared/eslint.config.js"   "$API_DIR/eslint.config.js"
copy_file "$TEMPLATES_DIR/shared/prettier.config.js" "$API_DIR/prettier.config.js"
copy_file "$TEMPLATES_DIR/shared/vitest.config.ts"   "$API_DIR/vitest.config.ts"
success "Shared templates copied."

step "Initializing package.json..."
if ! $DRY_RUN; then
  cd "$API_DIR"
fi

DEV_ENTRY="src/index.ts"
PLATFORM_SCRIPTS=""
BUILD_SCRIPT=$'\n    "build": "tsc",'
if [[ "$PLATFORM" == "lambda" ]]; then
  DEV_ENTRY="src/dev.ts"
  PLATFORM_SCRIPTS=$'\n    "build:lambda": "node esbuild.config.mjs",\n    "deploy": "pnpm run build:lambda && sam deploy",'
elif [[ "$PLATFORM" == "cloudflare" ]]; then
  # A bare `wrangler deploy` would publish the default (development) environment.
  # Refuse it; every deploy must name staging or production and stamps the
  # commit SHA into COMMIT_SHA so /health reports what is actually running.
  PLATFORM_SCRIPTS=$'\n    "deploy": "node -e \\"console.error(\'Refusing bare deploy of the development environment. Use: pnpm deploy:staging or pnpm deploy:production.\'); process.exit(1)\\"",\n    "deploy:staging": "wrangler deploy --env staging --var COMMIT_SHA:$(git rev-parse --short HEAD)",\n    "deploy:production": "wrangler deploy --env production --var COMMIT_SHA:$(git rev-parse --short HEAD)",\n    "build": "wrangler deploy --dry-run --outdir dist",'
  BUILD_SCRIPT=""
fi

# Pin the generating pnpm so the project keeps using it under corepack.
PNPM_VERSION="$(pnpm --version 2>/dev/null || echo 10.15.1)"

write_file "$API_DIR/package.json" << PKGJSON
{
  "name": "$PROJECT_NAME",
  "version": "0.0.1",
  "private": true,
  "type": "module",
  "packageManager": "pnpm@$PNPM_VERSION",
  "scripts": {$PLATFORM_SCRIPTS
    "dev": "tsx watch $DEV_ENTRY",$BUILD_SCRIPT
    "start": "node dist/index.js",
    "test": "vitest run",
    "test:watch": "vitest",
    "test:coverage": "vitest run --coverage",
    "lint": "eslint src/",
    "lint:fix": "eslint src/ --fix",
    "typecheck": "tsc --noEmit",
    "db:generate": "drizzle-kit generate",
    "db:migrate": "drizzle-kit migrate",
    "db:push": "drizzle-kit push",
    "db:studio": "drizzle-kit studio",
    "db:seed": "tsx src/db/seed.ts",
    "db:check-destructive": "node scripts/check-destructive-migrations.mjs",
    "db:check-drift": "tsx src/db/schema-drift.ts",
    "db:check-drift:strict": "tsx src/db/schema-drift.ts --strict"
  }
}
PKGJSON

success "package.json created."

# pnpm >= 10 refuses to run dependency build scripts it has not been told about,
# and newer releases fail `pnpm add` outright (ERR_PNPM_IGNORED_BUILDS) instead
# of warning. esbuild (tsx, vitest, drizzle-kit) needs its postinstall; workerd
# (wrangler) too. `onlyBuiltDependencies` is the pnpm 10 key, `allowBuilds` the
# pnpm 11+ key; both are listed so any corepack-selected pnpm honors one of them.
# (The "pnpm" field in package.json is ignored by pnpm 11+, so it must live here.)
if [[ "$PLATFORM" == "cloudflare" ]]; then
  BUILD_DEPS="esbuild workerd"
else
  BUILD_DEPS="esbuild"
fi
{
  echo "# Dependencies allowed to run install scripts. See scripts/setup-project.sh in Nerva."
  echo "onlyBuiltDependencies:"
  for dep in $BUILD_DEPS; do echo "  - $dep"; done
  echo "allowBuilds:"
  for dep in $BUILD_DEPS; do echo "  $dep: true"; done
} | write_file "$API_DIR/pnpm-workspace.yaml"
success "pnpm-workspace.yaml created (build scripts allowed for: $BUILD_DEPS)."

step "Installing production dependencies..."
# NOTE: keep these versions in sync with templates/snippets/package.json — the
# typecheck-templates CI job runs tsc against the snippets using those deps.
run_cmd pnpm add hono drizzle-orm postgres zod @hono/zod-validator
success "Production dependencies installed."

step "Installing dev dependencies..."
# NOTE: @types/node and @cloudflare/workers-types (added in the cloudflare
# branch below) also live in templates/snippets/package.json — bump in both
# places. typescript is pinned to its major because a new major can change how
# generated projects compile (TS 6 stopped auto-including @types/*); bump it
# deliberately, together with the snippets and the shared tsconfig templates.
run_cmd pnpm add -D vitest typescript@^6 eslint prettier drizzle-kit @types/node tsx \
  @eslint/js typescript-eslint @vitest/coverage-v8 @faker-js/faker
success "Dev dependencies installed."

step "Creating initial source files..."

if [[ "$PLATFORM" == "cloudflare" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/cloudflare/src/index.ts" "$API_DIR/src/index.ts"
  copy_file "$TEMPLATES_DIR/snippets/cloudflare/src/config.ts" "$API_DIR/src/config.ts"
elif [[ "$PLATFORM" == "lambda" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/index.ts" "$API_DIR/src/index.ts"
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/lambda.ts" "$API_DIR/src/lambda.ts"
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/dev.ts" "$API_DIR/src/dev.ts"
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/config.ts" "$API_DIR/src/config.ts"
  # @hono/aws-lambda is the adapter src/lambda.ts imports (Hono 5 moved it out of
  # the core package). node-server is the local dev server only.
  run_cmd pnpm add @hono/aws-lambda @hono/node-server
else
  copy_file "$TEMPLATES_DIR/snippets/node/src/index.ts" "$API_DIR/src/index.ts"
  copy_file "$TEMPLATES_DIR/snippets/node/src/config.ts" "$API_DIR/src/config.ts"
  run_cmd pnpm add @hono/node-server
fi

if $MULTI_TENANT; then
  write_file "$API_DIR/drizzle.config.ts" << 'DEOF'
import { defineConfig } from 'drizzle-kit';

export default defineConfig({
  // Tenancy tables (tenants registry + tenant-scoped resources) live in
  // src/tenancy/schema.ts alongside the base schema.
  schema: ['./src/db/schema.ts', './src/tenancy/schema.ts'],
  out: './src/db/migrations',
  dialect: 'postgresql',
  dbCredentials: {
    url: process.env.DATABASE_URL!,
  },
  verbose: true,
  strict: true,
});
DEOF
else
  write_file "$API_DIR/drizzle.config.ts" << 'DEOF'
import { defineConfig } from 'drizzle-kit';

export default defineConfig({
  schema: './src/db/schema.ts',
  out: './src/db/migrations',
  dialect: 'postgresql',
  dbCredentials: {
    url: process.env.DATABASE_URL!,
  },
  verbose: true,
  strict: true,
});
DEOF
fi

copy_file "$TEMPLATES_DIR/snippets/shared/src/db/schema.ts" "$API_DIR/src/db/schema.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/src/db/client.ts" "$API_DIR/src/db/client.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/src/db/soft-delete.ts" "$API_DIR/src/db/soft-delete.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/src/db/seed.ts" "$API_DIR/src/db/seed.ts"

if [[ "$PLATFORM" == "cloudflare" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/cloudflare/src/db/ping.ts" "$API_DIR/src/db/ping.ts"
  copy_file "$TEMPLATES_DIR/snippets/cloudflare/src/routes/health.ts" "$API_DIR/src/routes/health.ts"
elif [[ "$PLATFORM" == "lambda" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/db/ping.ts" "$API_DIR/src/db/ping.ts"
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/src/routes/health.ts" "$API_DIR/src/routes/health.ts"
else
  copy_file "$TEMPLATES_DIR/snippets/node/src/db/ping.ts" "$API_DIR/src/db/ping.ts"
  copy_file "$TEMPLATES_DIR/snippets/node/src/routes/health.ts" "$API_DIR/src/routes/health.ts"
fi

copy_file "$TEMPLATES_DIR/snippets/shared/tests/setup.ts" "$API_DIR/tests/setup.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/tests/soft-delete.test.ts" "$API_DIR/tests/soft-delete.test.ts"

# Test data factories (@faker-js/faker): a generic createFactory plus a
# userFactory for the users table, and an example test that documents usage.
copy_file "$TEMPLATES_DIR/snippets/shared/tests/fixtures/factory.ts" "$API_DIR/tests/fixtures/factory.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/tests/fixtures/index.ts" "$API_DIR/tests/fixtures/index.ts"
copy_file "$TEMPLATES_DIR/snippets/shared/tests/fixtures.test.ts" "$API_DIR/tests/fixtures.test.ts"

if [[ "$PLATFORM" == "cloudflare" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/cloudflare/tests/unit/health.test.ts" "$API_DIR/tests/unit/health.test.ts"
elif [[ "$PLATFORM" == "lambda" ]]; then
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/tests/unit/health.test.ts" "$API_DIR/tests/unit/health.test.ts"
  copy_file "$TEMPLATES_DIR/snippets/aws-lambda/tests/unit/config.test.ts" "$API_DIR/tests/unit/config.test.ts"
else
  copy_file "$TEMPLATES_DIR/snippets/node/tests/unit/health.test.ts" "$API_DIR/tests/unit/health.test.ts"
  copy_file "$TEMPLATES_DIR/snippets/node/tests/unit/config.test.ts" "$API_DIR/tests/unit/config.test.ts"
fi

success "Initial source files created."


# ---- Platform-specific setup ----
if [[ "$PLATFORM" == "cloudflare" ]]; then
  step "Setting up Cloudflare Workers..."
  # @cloudflare/workers-types backs the "types" entry in the cloudflare tsconfig
  run_cmd pnpm add -D wrangler @cloudflare/workers-types
  copy_file "$TEMPLATES_DIR/cloudflare-workers/wrangler.toml" "$API_DIR/wrangler.toml"

  write_file "$API_DIR/.dev.vars.example" << 'DVEOF'
# .dev.vars — Cloudflare Workers local environment variables
# This is the Workers equivalent of .env for local development.
# Copy this file to .dev.vars and fill in your values:
#   cp .dev.vars.example .dev.vars

ENVIRONMENT=development
LOG_LEVEL=debug
DATABASE_URL=postgresql://nerva:nerva_secret@localhost:5432/nerva_db
APP_VERSION=0.0.1
HEALTH_DB_TIMEOUT_MS=2000
# Required: at least 32 characters. Generate with: openssl rand -hex 32
JWT_SECRET=replace-me-with-a-secure-32+-character-secret
DVEOF

  success "Cloudflare Workers configured. Edit wrangler.toml with your resource IDs."
elif [[ "$PLATFORM" == "lambda" ]]; then
  step "Setting up AWS Lambda (SAM)..."
  run_cmd pnpm add -D esbuild
  copy_file "$TEMPLATES_DIR/aws-lambda/template.yaml"      "$API_DIR/template.yaml"
  copy_file "$TEMPLATES_DIR/aws-lambda/samconfig.toml"     "$API_DIR/samconfig.toml"
  copy_file "$TEMPLATES_DIR/aws-lambda/esbuild.config.mjs" "$API_DIR/esbuild.config.mjs"
  copy_file "$TEMPLATES_DIR/aws-lambda/docker-compose.yml" "$API_DIR/docker-compose.yml"

  make_dirs "$TARGET_DIR/.github/workflows"
  copy_file "$TEMPLATES_DIR/aws-lambda/deploy.yml" "$TARGET_DIR/.github/workflows/deploy.yml"

  write_file "$API_DIR/.env.example" << 'LENVEOF'
# Local development only -- deployed functions get their environment from
# template.yaml parameters (sam deploy --parameter-overrides).
NODE_ENV=development
PORT=3000
DATABASE_URL=postgresql://nerva:nerva_secret@localhost:5432/nerva_db
LOG_LEVEL=debug
APP_VERSION=0.0.1
HEALTH_DB_TIMEOUT_MS=2000
# Required in production (min 32 chars). Generate with: openssl rand -hex 32
# The value below is for local development only. It is public, and the API
# refuses to start with it when NODE_ENV is production.
JWT_SECRET=dev-secret-change-me-in-production-min-32-chars
LENVEOF

  if ! command -v sam &>/dev/null; then
    warn "AWS SAM CLI not found. Install it before deploying:"
    warn "  https://docs.aws.amazon.com/serverless-application-model/latest/developerguide/install-sam-cli.html"
  fi

  success "AWS Lambda configured. Edit samconfig.toml with your stack name and region."
elif [[ "$PLATFORM" == "railway" ]]; then
  step "Setting up Railway..."
  # Railway builds the same multi-stage image as the Node.js target
  copy_file "$TEMPLATES_DIR/node-server/Dockerfile" "$API_DIR/Dockerfile"
  copy_file "$TEMPLATES_DIR/node-server/.dockerignore" "$API_DIR/.dockerignore"
  copy_file "$TEMPLATES_DIR/node-server/docker-compose.yml" "$API_DIR/docker-compose.yml"
  copy_file "$TEMPLATES_DIR/railway/railway.toml" "$API_DIR/railway.toml"
  copy_file "$TEMPLATES_DIR/railway/nixpacks.toml" "$API_DIR/nixpacks.toml"

  write_file "$API_DIR/.env.example" << 'RENVEOF'
# Local development values. On Railway, set variables on the service
# (Variables tab) instead. Wire the managed PostgreSQL with a reference
# variable:
#   DATABASE_URL=${{Postgres.DATABASE_URL}}
# Railway injects PORT automatically; the server binds it at startup.
NODE_ENV=development
PORT=3000
DATABASE_URL=postgresql://nerva:nerva_secret@localhost:5432/nerva_db
LOG_LEVEL=debug
APP_VERSION=0.0.1
HEALTH_DB_TIMEOUT_MS=2000
# Required in production (min 32 chars). Generate with: openssl rand -hex 32
# The value below is for local development only. It is public, and the API
# refuses to start with it when NODE_ENV is production.
JWT_SECRET=dev-secret-change-me-in-production-min-32-chars
RENVEOF

  if ! command -v railway &>/dev/null; then
    warn "Railway CLI not found. Optional -- GitHub auto-deploy works without it:"
    warn "  https://docs.railway.com/guides/cli"
  fi

  success "Railway configured. Connect the repo in Railway and set Root Directory to 'api'."
elif [[ "$PLATFORM" == "fly" ]]; then
  step "Setting up Fly.io..."
  # Fly.io builds the same multi-stage image as the Node.js target
  copy_file "$TEMPLATES_DIR/node-server/Dockerfile" "$API_DIR/Dockerfile"
  copy_file "$TEMPLATES_DIR/node-server/.dockerignore" "$API_DIR/.dockerignore"
  copy_file "$TEMPLATES_DIR/node-server/docker-compose.yml" "$API_DIR/docker-compose.yml"
  copy_file "$TEMPLATES_DIR/fly/fly.toml" "$API_DIR/fly.toml"

  write_file "$API_DIR/.env.example" << 'FENVEOF'
# Local development values. On Fly.io, non-secret config lives in the [env]
# section of fly.toml; secrets are set with flyctl and override [env]:
#   fly secrets set JWT_SECRET=$(openssl rand -hex 32)
# Attaching Managed Postgres (fly mpg attach) sets DATABASE_URL automatically.
NODE_ENV=development
PORT=3000
DATABASE_URL=postgresql://nerva:nerva_secret@localhost:5432/nerva_db
LOG_LEVEL=debug
APP_VERSION=0.0.1
HEALTH_DB_TIMEOUT_MS=2000
# Required in production (min 32 chars). Generate with: openssl rand -hex 32
# The value below is for local development only. It is public, and the API
# refuses to start with it when NODE_ENV is production.
JWT_SECRET=dev-secret-change-me-in-production-min-32-chars
FENVEOF

  if ! command -v fly &>/dev/null && ! command -v flyctl &>/dev/null; then
    warn "Fly.io CLI (flyctl) not found. Install it before deploying:"
    warn "  https://fly.io/docs/flyctl/install/"
  fi

  success "Fly.io configured. Run 'fly launch --no-deploy' from api/ to set the app name in fly.toml."
else
  step "Setting up Node.js / Docker..."
  copy_file "$TEMPLATES_DIR/node-server/Dockerfile" "$API_DIR/Dockerfile"
  copy_file "$TEMPLATES_DIR/node-server/.dockerignore" "$API_DIR/.dockerignore"
  copy_file "$TEMPLATES_DIR/node-server/docker-compose.yml" "$API_DIR/docker-compose.yml"

  write_file "$API_DIR/.env.example" << 'ENVEOF'
NODE_ENV=development
PORT=3000
DATABASE_URL=postgresql://nerva:nerva_secret@localhost:5432/nerva_db
LOG_LEVEL=debug
APP_VERSION=0.0.1
HEALTH_DB_TIMEOUT_MS=2000
# Required in production (min 32 chars). Generate with: openssl rand -hex 32
# The value below is for local development only. It is public, and the API
# refuses to start with it when NODE_ENV is production.
JWT_SECRET=dev-secret-change-me-in-production-min-32-chars
ENVEOF

  success "Node.js / Docker configured."
fi

# ---- Migration safety ----
step "Setting up migration safety checks..."
# Destructive-DDL guard: dependency-free copy of the framework script, run as
# `pnpm db:check-destructive` and by .github/workflows/schema-drift.yml.
copy_file "$SCRIPT_DIR/check-destructive-migrations.js" "$API_DIR/scripts/check-destructive-migrations.mjs"
# Production schema drift check (`pnpm db:check-drift[:strict]`), driven by
# PROD_DATABASE_URL only. Both workflows degrade to a notice until the
# PROD_DATABASE_URL repository secret is configured.
copy_file "$TEMPLATES_DIR/snippets/shared/src/db/schema-drift.ts" "$API_DIR/src/db/schema-drift.ts"
copy_file "$TEMPLATES_DIR/shared/workflows/schema-drift.yml"   "$TARGET_DIR/.github/workflows/schema-drift.yml"
copy_file "$TEMPLATES_DIR/shared/workflows/schema-applied.yml" "$TARGET_DIR/.github/workflows/schema-applied.yml"
success "Migration safety checks configured (db:check-destructive, db:check-drift)."

# ---- Multi-tenancy (optional) ----
if $MULTI_TENANT; then
  step "Setting up multi-tenancy..."

  make_dirs "$API_DIR/src/tenancy"
  copy_file "$TEMPLATES_DIR/snippets/shared/src/tenancy/config.ts"       "$API_DIR/src/tenancy/config.ts"
  copy_file "$TEMPLATES_DIR/snippets/shared/src/tenancy/schema.ts"       "$API_DIR/src/tenancy/schema.ts"
  copy_file "$TEMPLATES_DIR/snippets/shared/src/tenancy/middleware.ts"   "$API_DIR/src/tenancy/middleware.ts"
  copy_file "$TEMPLATES_DIR/snippets/shared/src/tenancy/row-scope.ts"    "$API_DIR/src/tenancy/row-scope.ts"
  copy_file "$TEMPLATES_DIR/snippets/shared/src/tenancy/schema-scope.ts" "$API_DIR/src/tenancy/schema-scope.ts"

  # RLS policies ship as a SQL template to paste into a custom Drizzle
  # migration (pnpm drizzle-kit generate --custom --name enable-rls).
  copy_file "$TEMPLATES_DIR/multi-tenant/rls-policies.sql" "$API_DIR/src/db/rls-policies.sql"

  # Tenant-isolation tests: resolution + query scoping run everywhere; the
  # live RLS/search_path suite activates when TENANCY_TEST_DATABASE_URL is set.
  copy_file "$TEMPLATES_DIR/snippets/shared/tests/tenancy.test.ts" "$API_DIR/tests/tenancy.test.ts"

  # Factories for the tenants and projects tables, re-exported from tests/fixtures.
  copy_file "$TEMPLATES_DIR/snippets/shared/tests/fixtures/tenancy.ts" "$API_DIR/tests/fixtures/tenancy.ts"
  append_file "$API_DIR/tests/fixtures/index.ts" << 'MTFIXEOF'
export { tenantFactory, projectFactory } from './tenancy.js';
MTFIXEOF

  if [[ "$PLATFORM" == "cloudflare" ]]; then
    ENV_EXAMPLE_FILE=".dev.vars.example"
  else
    ENV_EXAMPLE_FILE=".env.example"
  fi
  append_file "$API_DIR/$ENV_EXAMPLE_FILE" << 'MTENVEOF'

# --- Multi-tenancy ---
# Isolation strategy: row (shared tables + tenant_id + RLS, the default) or
# schema (one PostgreSQL schema per tenant). See src/tenancy/config.ts.
TENANCY_STRATEGY=row
# Base domain for subdomain tenant resolution (acme.api.example.com -> acme).
# Remove or leave unset to disable the subdomain source.
TENANCY_BASE_DOMAIN=api.example.com
# Optional overrides (defaults shown):
# TENANCY_HEADER_NAME=X-Tenant-ID
# TENANCY_JWT_CLAIM=tenant_id
MTENVEOF

  success "Multi-tenancy configured (src/tenancy/, strategy '${CYAN}row${NC}' by default)."
fi

# ---- Postman collection ----
step "Generating Postman collection..."

if [[ "$PLATFORM" == "cloudflare" ]]; then
  DEV_BASE_URL="http://localhost:8787"
  PLATFORM_LABEL="Cloudflare Workers"
  DEV_STEPS=$'npx wrangler dev          # start the local dev server'
elif [[ "$PLATFORM" == "lambda" ]]; then
  DEV_BASE_URL="http://localhost:3000"
  PLATFORM_LABEL="AWS Lambda"
  DEV_STEPS=$'docker compose up -d      # start PostgreSQL\npnpm dev                  # start the dev server'
elif [[ "$PLATFORM" == "railway" ]]; then
  DEV_BASE_URL="http://localhost:3000"
  PLATFORM_LABEL="Railway"
  DEV_STEPS=$'docker compose up -d      # start PostgreSQL\npnpm dev                  # start the dev server'
elif [[ "$PLATFORM" == "fly" ]]; then
  DEV_BASE_URL="http://localhost:3000"
  PLATFORM_LABEL="Fly.io"
  DEV_STEPS=$'docker compose up -d      # start PostgreSQL\npnpm dev                  # start the dev server'
else
  DEV_BASE_URL="http://localhost:3000"
  PLATFORM_LABEL="Node.js / Docker"
  DEV_STEPS=$'docker compose up -d      # start PostgreSQL\npnpm dev                  # start the dev server'
fi

make_dirs "$TARGET_DIR/postman"

write_file "$TARGET_DIR/postman/collection.json" << COLEOF
{
  "info": {
    "name": "$PROJECT_NAME",
    "description": "Starter Postman collection for the $PROJECT_NAME API. Health holds the built-in endpoints and works immediately; Auth and Resources fill in as endpoints are generated. A collection-level pre-request script injects an Authorization header on every request once auth_token is set in the active environment.",
    "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
  },
  "event": [
    {
      "listen": "prerequest",
      "script": {
        "type": "text/javascript",
        "exec": [
          "// Inject the bearer token when auth_token is set in the active scope",
          "const token = pm.variables.get('auth_token');",
          "if (token) {",
          "  pm.request.headers.upsert({ key: 'Authorization', value: 'Bearer ' + token });",
          "}"
        ]
      }
    }
  ],
  "variable": [
    { "key": "base_url", "value": "$DEV_BASE_URL", "type": "string" },
    { "key": "auth_token", "value": "", "type": "string" }
  ],
  "item": [
    {
      "name": "Health",
      "description": "Built-in service endpoints available immediately after setup.",
      "item": [
        {
          "name": "Health check",
          "event": [
            {
              "listen": "test",
              "script": {
                "type": "text/javascript",
                "exec": [
                  "pm.test('status is 200', function () {",
                  "  pm.response.to.have.status(200);",
                  "});"
                ]
              }
            }
          ],
          "request": {
            "method": "GET",
            "header": [],
            "url": "{{base_url}}/health",
            "description": "Returns service status, including database connectivity."
          },
          "response": []
        },
        {
          "name": "API root",
          "request": {
            "method": "GET",
            "header": [],
            "url": "{{base_url}}/",
            "description": "Returns the API name and version."
          },
          "response": []
        }
      ]
    },
    {
      "name": "Auth",
      "description": "Authentication endpoints. The Login request stores the returned token in the active environment as auth_token, which the collection pre-request script injects on subsequent requests.",
      "item": [
        {
          "name": "Login",
          "event": [
            {
              "listen": "test",
              "script": {
                "type": "text/javascript",
                "exec": [
                  "// Store the token so the collection pre-request script can inject it",
                  "if (pm.response.code === 200) {",
                  "  const body = pm.response.json();",
                  "  const token = body.token || (body.data && body.data.token);",
                  "  if (token) {",
                  "    pm.environment.set('auth_token', token);",
                  "  }",
                  "}"
                ]
              }
            }
          ],
          "request": {
            "method": "POST",
            "header": [
              { "key": "Content-Type", "value": "application/json" }
            ],
            "body": {
              "mode": "raw",
              "raw": "{\n  \"email\": \"user@example.com\",\n  \"password\": \"change-me\"\n}",
              "options": { "raw": { "language": "json" } }
            },
            "url": "{{base_url}}/auth/login",
            "description": "Available once auth endpoints are generated (api-authentication skill or /build-from-schema Phase 4)."
          },
          "response": []
        }
      ]
    },
    {
      "name": "Resources",
      "description": "Generated CRUD endpoints land here. Regenerate this collection from the OpenAPI spec after running /build-from-schema -- see the README for the command.",
      "item": []
    }
  ]
}
COLEOF

write_file "$TARGET_DIR/postman/environment.json" << PMENVEOF
{
  "name": "$PROJECT_NAME (local)",
  "values": [
    {
      "key": "base_url",
      "value": "$DEV_BASE_URL",
      "type": "default",
      "enabled": true
    },
    {
      "key": "auth_token",
      "value": "",
      "type": "secret",
      "enabled": true
    }
  ],
  "_postman_variable_scope": "environment"
}
PMENVEOF

success "Postman collection and environment created."

# ---- Project README ----
step "Generating project README..."

{
  cat << READMEDYN
# $PROJECT_NAME

A Nerva API project for the $PLATFORM_LABEL target. Service code lives in [api/](api/), documentation in [docs/](docs/), and a ready-to-import Postman collection in [postman/](postman/).

## Quickstart

\`\`\`bash
cd api
$DEV_STEPS
pnpm test                 # run the test suite
\`\`\`

The dev server listens at $DEV_BASE_URL -- verify with a GET to /health.

## Test data

\`api/tests/fixtures/\` holds faker-backed factories. \`userFactory()\` builds an
insert-ready user, \`userFactory({ name: 'Custom' })\` overrides fields, and
\`userFactory.createMany(5)\` builds a batch with unique emails. Call
\`seedFactories()\` at the top of a test for reproducible data. Add one factory
per table and re-export it from \`tests/fixtures/index.ts\`;
\`tests/fixtures.test.ts\` shows the pattern.
READMEDYN
  if [[ "$PLATFORM" == "cloudflare" ]]; then
    cat << 'READMECF'

## Deploying to Cloudflare Workers

`api/wrangler.toml` defines `staging` and `production` environments. Production
serves only its custom domain: `workers_dev` and `preview_urls` are off so there
is no unguarded `*.workers.dev` ingress. Every deploy stamps the commit into the
`COMMIT_SHA` var, which `/health` reports.

```bash
cd api
pnpm run build              # wrangler dry-run bundle, no upload
pnpm deploy:staging         # wrangler deploy --env staging
pnpm deploy:production      # wrangler deploy --env production
```

`pnpm run deploy` on its own is refused: it would publish the default
(development) environment. Set secrets per environment with
`wrangler secret put <NAME> --env <staging|production>`.
READMECF
  fi
  if [[ "$PLATFORM" == "lambda" ]]; then
    cat << 'READMELAMBDA'

## Deploying to AWS Lambda

The API deploys as a single Lambda function behind an API Gateway **HTTP API**
(payload format 2.0), defined in `api/template.yaml` (AWS SAM). Hono's
`@hono/aws-lambda` adapter (`api/src/lambda.ts`) translates Lambda events into
standard Requests, so the same app code runs locally, in tests, and on Lambda.

```bash
cd api
pnpm build:lambda           # bundle src/lambda.ts -> dist/lambda.mjs (esbuild)
sam deploy --guided         # first deploy: interactive, updates samconfig.toml
pnpm run deploy             # subsequent deploys: build + sam deploy
```

Secrets are `NoEcho` CloudFormation parameters -- pass them at deploy time
instead of committing them:

```bash
sam deploy --parameter-overrides "DatabaseUrl=$DATABASE_URL JwtSecret=$JWT_SECRET"
```

CI/CD: `.github/workflows/deploy.yml` deploys on every push to `main` using
GitHub OIDC (no long-lived AWS keys). The one-time IAM setup is documented in
comments at the top of that file.

### Cold start optimization

The defaults in `api/template.yaml` are chosen with cold starts in mind:

- **Single-file bundle.** esbuild emits one minified `lambda.mjs`, so there is
  no `node_modules` tree to unzip and resolve during init. Keep it that way:
  prefer small dependencies and let tree-shaking work.
- **arm64 (Graviton).** Cheaper per millisecond and generally faster cold
  starts than x86_64.
- **Memory = CPU.** Lambda allocates CPU proportionally to memory; 512 MB is
  the configured floor. If p99 latency matters, benchmark 1024-1769 MB with
  [AWS Lambda Power Tuning](https://github.com/alexcasalboni/aws-lambda-power-tuning) --
  more memory often costs *less* overall because invocations finish sooner.
- **Reuse connections across invocations.** Anything created at module scope
  survives warm invocations. Keep the Postgres pool small (`max: 1` per
  instance) and point `DatabaseUrl` at **RDS Proxy** (or a serverless driver
  such as Neon) so concurrent Lambda instances cannot exhaust database
  connections.
- **Provisioned concurrency** is the lever for latency-critical endpoints --
  `template.yaml` ships a commented block. SnapStart is not available for
  Node.js runtimes.
- **Avoid heavy top-level work.** Defer rarely used SDK clients and remote
  config fetches until first use; top-level code runs inside the billed init
  phase.

### Container-based alternative (Lambda Web Adapter)

To run the Node.js *server* build on Lambda without code changes, package it
as a container image with the
[AWS Lambda Web Adapter](https://github.com/awslabs/aws-lambda-web-adapter),
which proxies Lambda events to the HTTP port the server listens on. Useful for
container-only dependencies or bundles beyond the 250 MB zip limit; the
trade-off is slower cold starts than the zip deployment this project uses.
READMELAMBDA
  elif [[ "$PLATFORM" == "railway" ]]; then
    cat << 'READMERAILWAY'

## Deploying to Railway

The API deploys to [Railway](https://railway.com) as a Docker service: Railway
builds `api/Dockerfile` (the same hardened multi-stage image as the Node.js
target), and `api/railway.toml` configures the build, health check, start
command, and restart policy -- so what deploys is exactly what
`docker compose up` runs locally.

### One-time setup

1. Create a project with a database: in the [dashboard](https://railway.com/new)
   choose **Deploy PostgreSQL**, then **New -> GitHub Repo** to add the API
   service from this repository. (CLI: `railway init`, then
   `railway add --database postgres`.)
2. Point the service at the API: **Settings -> Source -> Root Directory** =
   `api`, so Railway picks up `railway.toml` and the `Dockerfile`.
3. Set service variables (**Variables** tab). `${{Postgres.DATABASE_URL}}` is
   a Railway reference variable that resolves to the managed database:

   | Variable | Value |
   |----------|-------|
   | `DATABASE_URL` | `${{Postgres.DATABASE_URL}}` |
   | `JWT_SECRET` | output of `openssl rand -hex 32` |
   | `NODE_ENV` | `production` |
   | `LOG_LEVEL` | `info` |

   Railway injects `PORT` automatically; the server binds it at startup.

### Deploys

Railway auto-deploys every push to the connected branch. Each deploy must
answer on `/health` (`healthcheckPath` in `railway.toml`) before traffic
switches over; a failing check keeps the previous deployment live. To deploy
from the CLI instead, run `railway up` from `api/`.

Run database migrations against the Railway database from your machine:

```bash
railway run pnpm db:migrate
```

### Nixpacks alternative

To build without the Dockerfile, set `builder = "NIXPACKS"` in
`api/railway.toml`; `api/nixpacks.toml` pins pnpm + Node 22 and the
build/start commands. The Dockerfile build stays the default because it ships
the exact image you can test locally.
READMERAILWAY
  elif [[ "$PLATFORM" == "fly" ]]; then
    cat << 'READMEFLY'

## Deploying to Fly.io

The API deploys to [Fly.io](https://fly.io) as Machines built from
`api/Dockerfile` (the same hardened multi-stage image as the Node.js target),
configured by `api/fly.toml` -- so what deploys is exactly what
`docker compose up` runs locally.

### One-time setup

1. Install [flyctl](https://fly.io/docs/flyctl/install/) and sign in with
   `fly auth login`.
2. Create the app from `api/` -- `fly launch` adopts the existing `fly.toml`,
   prompts for a globally unique app name, and writes it back:

   ```bash
   cd api
   fly launch --no-deploy
   ```

3. Create and attach [Managed Postgres](https://fly.io/docs/mpg/). Attaching
   sets the `DATABASE_URL` secret on the app automatically:

   ```bash
   fly mpg create
   fly mpg attach <cluster-id> -a <app-name>
   ```

4. Set the remaining secrets (non-secret config lives in the `[env]` section
   of `fly.toml`):

   ```bash
   fly secrets set JWT_SECRET=$(openssl rand -hex 32)
   ```

### Deploys

```bash
fly deploy                  # build and deploy from api/
```

Each deploy must answer on `/health` (`[[http_service.checks]]` in `fly.toml`)
before Machines take traffic; a failing check keeps the previous version live.
Fly.io does not auto-deploy from GitHub -- for continuous deployment, add a
[GitHub Actions workflow](https://fly.io/docs/launch/continuous-deployment-with-github-actions/)
that runs `flyctl deploy --remote-only` with a `FLY_API_TOKEN` secret.

### Scaling

`fly.toml` keeps at least one Machine running (`min_machines_running = 1`) and
stops idle Machines; stopped Machines restart automatically on incoming
traffic. The ceiling is the number of Machines that exist, so create three for
min 1 / max 3 autoscaling:

```bash
fly scale count 3
```

### Migrations

Run database migrations against the Fly.io database from your machine through
a local proxy:

```bash
fly mpg proxy               # forwards a local port to the database
DATABASE_URL=<proxied-connection-string> pnpm db:migrate
```

A `release_command` in `fly.toml` could run migrations on each deploy instead,
but the production image prunes dev dependencies (no drizzle-kit), so the
proxy approach is the default -- see the comments in `fly.toml`.
READMEFLY
  fi
  if $MULTI_TENANT; then
    cat << 'READMEMT'

## Multi-tenancy

This project was generated with `--multi-tenant`. Tenant isolation lives in
`api/src/tenancy/`:

| File | Purpose |
|------|---------|
| `config.ts` | Strategy selection (`TENANCY_STRATEGY=row\|schema`) + resolution settings |
| `schema.ts` | `tenants` registry table, `tenantScopedColumns()` helper, example scoped table |
| `middleware.ts` | Resolves the tenant per request from JWT claim, subdomain, or `X-Tenant-ID` header |
| `row-scope.ts` | Row strategy: tenant-filtered query facade + `withTenant()` RLS transaction helper |
| `schema-scope.ts` | Schema strategy: per-tenant schema creation + `search_path` transaction helper |

Two isolation strategies are supported, selected via `TENANCY_STRATEGY` in the
environment:

- **row** (default): all tenants share tables; every tenant-scoped table has a
  `tenant_id` column, every query is filtered by it, and PostgreSQL Row Level
  Security (`api/src/db/rls-policies.sql`) enforces the boundary in the
  database even if a query forgets the filter. Apply the policies with a
  custom migration: `pnpm drizzle-kit generate --custom --name enable-rls`,
  paste the SQL in, then `pnpm drizzle-kit migrate`.
- **schema**: each tenant gets its own PostgreSQL schema; queries run inside
  `withTenantSchema()`, which points `search_path` at the tenant's schema for
  the duration of a transaction.

Wire the resolver into the app and scope every query:

```typescript
import { tenantResolver, getTenant } from './tenancy/middleware.js';
import { createTenantDb } from './tenancy/row-scope.js';
import { tenants, projects, type Tenant } from './tenancy/schema.js';

app.use('/api/*', tenantResolver({
  baseDomain: config.TENANCY_BASE_DOMAIN,
  lookupTenant: async (ref) =>
    db.query.tenants.findFirst({
      where: ref.source === 'subdomain'
        ? eq(tenants.slug, ref.value)
        : eq(tenants.id, ref.value),
    }),
}));

app.get('/api/projects', async (c) => {
  const tenant = getTenant<Tenant>(c);
  const tdb = createTenantDb(db, tenant.id);
  return c.json(await tdb.findMany(projects));
});
```

`api/tests/tenancy.test.ts` covers tenant resolution and query scoping out of
the box; set `TENANCY_TEST_DATABASE_URL` to also run the live PostgreSQL
suite that proves RLS and `search_path` isolation end to end.

The trade-offs between the two strategies (and when to pick which) are
documented in the Nerva framework repo under
`docs/api-development/multi-tenancy.md`.
READMEMT
  fi
  cat << 'READMEMIGRATION'

## Migration safety

Two checks guard the database schema. Run them from `api/`:

```bash
pnpm db:check-destructive                              # scan migrations for DROP/TRUNCATE/etc. (no DB needed)
PROD_DATABASE_URL=postgres://... pnpm db:check-drift         # prod has every declared table/column/enum (lenient)
PROD_DATABASE_URL=postgres://... pnpm db:check-drift:strict  # also fails on committed-but-unapplied migrations
```

`scripts/check-destructive-migrations.mjs` fails when a committed migration in
`src/db/migrations/` contains destructive DDL. Allowlist a reviewed exception
with a header comment in the migration file (the reason is required):

```sql
-- nerva:allow-destructive: <why this destructive change is safe>
```

`src/db/schema-drift.ts` compares `src/db/schema.ts` against the database in
`PROD_DATABASE_URL` (never `DATABASE_URL`). `.github/workflows/schema-drift.yml`
runs both checks on pull requests that touch `api/src/db/**`;
`.github/workflows/schema-applied.yml` runs the strict check daily and opens a
`schema-drift` issue when production is behind. Add the `PROD_DATABASE_URL`
repository secret (a read-only role is enough) to activate the drift steps;
until then they print a notice and pass.
READMEMIGRATION
  cat << 'READMESTATIC'

## Postman

`postman/collection.json` is a Postman Collection (v2.1 format) organized into three folders: **Health** (works immediately), **Auth**, and **Resources** (populated as endpoints are generated). `postman/environment.json` is the matching local environment defining `base_url` and `auth_token`.

To import and run:

1. In Postman, click **Import** and drop in `postman/collection.json` and `postman/environment.json`.
2. Pick the imported environment in the environment selector (top right).
3. With the dev server running, send **Health > Health check**.

Authenticated requests are handled by the collection-level pre-request script: once `auth_token` has a value, every request gets an `Authorization: Bearer <token>` header. The **Auth > Login** request fills `auth_token` automatically from a successful login response; until auth endpoints exist, paste a token into the environment manually.

### Regenerating the collection from an OpenAPI spec

Once the API has an OpenAPI spec (the Nerva pipeline writes one to `docs/openapi.yaml`), regenerate the collection so it covers every endpoint:

```bash
npx --yes --package=openapi-to-postmanv2 openapi2postmanv2 \
  -s docs/openapi.yaml -o postman/collection.json -p \
  -O folderStrategy=Tags
```

In a Nerva framework checkout, `./scripts/generate-openapi-docs.sh` runs this conversion automatically after exporting the spec, and additionally re-applies the `base_url`/`auth_token` variables and the auth pre-request script. Re-import the file in Postman to pick up changes; `postman/environment.json` is never overwritten, so your tokens and URLs survive regeneration.
READMESTATIC
} | write_file "$TARGET_DIR/README.md"

success "README created."

# ---- .gitignore ----
write_file "$API_DIR/.gitignore" << 'GEOF'
node_modules/
dist/
.env
.env.local
.env.*.local
*.log
.wrangler/
.dev.vars
.aws-sam/
coverage/
.DS_Store
GEOF

# ---- Summary ----
echo ""
echo -e "${GREEN}============================================${NC}"
if $DRY_RUN; then
  echo -e "${GREEN} Dry-run complete — no files were created${NC}"
else
  echo -e "${GREEN} Project created successfully!${NC}"
fi
echo -e "${GREEN}============================================${NC}"
echo ""
echo -e "  Name:      ${CYAN}$PROJECT_NAME${NC}"
echo -e "  Platform:  ${CYAN}$PLATFORM${NC}"
if $MULTI_TENANT; then
  echo -e "  Tenancy:   ${CYAN}multi-tenant${NC} (row strategy default; see api/src/tenancy/)"
fi
echo -e "  Location:  ${CYAN}$API_DIR${NC}"
echo ""
if ! $DRY_RUN; then
  echo "  Next steps:"
  echo "    cd $PROJECT_NAME/api"
  if [[ "$PLATFORM" == "cloudflare" ]]; then
    echo "    npx wrangler dev          # Start local dev server"
  elif [[ "$PLATFORM" == "lambda" ]]; then
    echo "    docker compose up -d      # Start PostgreSQL"
    echo "    pnpm dev                  # Start dev server"
    echo "    pnpm build:lambda         # Bundle for Lambda"
    echo "    sam deploy --guided       # First AWS deploy"
  elif [[ "$PLATFORM" == "railway" ]]; then
    echo "    docker compose up -d      # Start PostgreSQL"
    echo "    pnpm dev                  # Start dev server"
    echo "    railway init              # Create Railway project (or connect GitHub)"
    echo "    railway up                # Deploy from the CLI"
  elif [[ "$PLATFORM" == "fly" ]]; then
    echo "    docker compose up -d      # Start PostgreSQL"
    echo "    pnpm dev                  # Start dev server"
    echo "    fly launch --no-deploy    # Create the Fly.io app (adopts fly.toml)"
    echo "    fly deploy                # Deploy to Fly.io"
  else
    echo "    docker compose up -d      # Start PostgreSQL"
    echo "    pnpm dev                  # Start dev server"
  fi
  echo "    pnpm test                 # Run tests"
  echo "    pnpm db:check-destructive # Scan migrations for destructive DDL"
  echo ""
  echo "  Postman:"
  echo "    Import postman/collection.json and postman/environment.json"
  echo "    to start testing endpoints immediately."
  echo ""
fi
