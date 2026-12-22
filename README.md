# Nerva

A Claude Code-integrated API & backend development framework with TypeScript, Hono, Drizzle ORM, and automated schema-to-API pipelines.

> Named after Marcus Cocceius Nerva — the Roman Emperor known for pragmatic governance and building stable foundations — this framework brings those same qualities to API development.

[![CI](https://github.com/PMDevSolutions/Nerva/actions/workflows/ci.yml/badge.svg)](https://github.com/PMDevSolutions/Nerva/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Patreon](https://img.shields.io/badge/Patreon-Support-orange?logo=patreon)](https://www.patreon.com/PaulMakesThings?utm_source=github)
[![All Contributors](https://img.shields.io/github/all-contributors/PMDevSolutions/Nerva?color=ee8449&style=flat-square)](#contributors)

Claude writes this code. What goes wrong, and how it gets caught, is on my [Patreon](https://www.patreon.com/PaulMakesThings?utm_source=github), free to read.

---

## What This Framework Provides

- **24 Custom Agents** — Specialized AI agents for backend architecture, database design, testing, security, deployment, and more
- **12 Development Skills** — Automated workflows for schema parsing, TDD, route generation, authentication, validation, documentation
- **10-Phase Schema-to-API Pipeline** — Convert OpenAPI specs into fully working, tested API servers with a single command
- **TDD-Mandatory Development** — Integration tests written before route handlers, hard gate enforced
- **Five Deployment Targets** — Cloudflare Workers (edge), Node.js (Docker), AWS Lambda (SAM), Railway (PaaS), or Fly.io (global containers) with one config change
- **Testing Stack** — Vitest, supertest, contract tests against OpenAPI, k6 load tests
- **Schema-First Design** — Database schemas, types, and validators all derived from your API spec

## Prerequisites

- **Node.js** 20 or later
- **pnpm** 9 or later (`corepack enable && corepack prepare pnpm@latest --activate`)
- **Claude Code** ([claude.ai/code](https://claude.ai/code)) — agents and skills require Claude Code
- **PostgreSQL** 15+ (or Docker for local development)

## Quick Start

```bash
# Clone the repository
git clone https://github.com/PMDevSolutions/Nerva.git
cd Nerva
pnpm install

# Initialize a new API project
./scripts/setup-project.sh my-api --cloudflare   # or --node / --lambda / --railway / --fly
# add --multi-tenant for tenant-isolated SaaS scaffolding

# Start development
cd api && pnpm dev
```

> **New to Nerva?** Two complete working examples show both deployment paths:
> - [Todo API example](examples/todo-api-cloudflare/) — Cloudflare Workers (edge) with CRUD, D1, Zod validation, and tests.
> - [Blog API example](examples/blog-api-node/) — Node.js/Docker (server) with related resources (users → posts → comments), JWT auth with refresh tokens, offset pagination, PostgreSQL + Drizzle migrations, and Docker Compose orchestration.

## Pipelines

### Schema-to-API (Autonomous)

```
/build-from-schema openapi-spec.yaml
```

Runs a 10-phase autonomous pipeline:

```
[0] Schema Intake   → Parse OpenAPI spec → build-spec.json
[1] Database Design  → Drizzle schema + initial migration
[2] TDD Gate (Hard)  → Failing integration tests for every endpoint (RED)
[3] Route Generation → Hono handlers that pass the tests (GREEN)
[4] Auth & Middleware → JWT/OAuth2, rate limiting, CORS, Zod validation
[5] API Testing      → Integration tests, contract tests, load tests
[6] Documentation    → OpenAPI docs, Postman collection, API README
[7] Quality Gate     → Type check + coverage + security audit
[8] Deploy Config    → Dockerfile, wrangler.toml, CI/CD pipeline
[9] Report           → Build report with endpoint inventory + test results
```

### From Conversation

```
/build-from-conversation
```

Structured interview (7-10 questions) that generates an OpenAPI spec, then feeds into the pipeline above.

### From Aurelius (Full-Stack Workflow)

```
/build-from-aurelius path/to/build-spec.json
```

Takes an [Aurelius](https://github.com/PMDevSolutions/Aurelius) frontend `build-spec.json` and generates the matching backend API. This enables a full-stack workflow: design in Figma, build frontend with Aurelius, generate backend with Nerva, share a typed API client.

See the [Aurelius → Nerva walkthrough](docs/schema-to-api/aurelius-pipeline.md) for a worked example: a frontend `build-spec.json`, the OpenAPI spec it generates, the component-to-endpoint mapping, and the typed client that bridges both sides.

## Directory Structure

```
project-root/
├── api/                    # Generated API application
│   ├── src/
│   │   ├── routes/         # Hono route handlers
│   │   ├── db/
│   │   │   ├── schema/     # Drizzle schema files
│   │   │   └── migrations/ # Database migrations
│   │   ├── middleware/      # Auth, validation, rate limiting, CORS
│   │   ├── services/       # Business logic layer
│   │   └── types/          # Generated TypeScript types + Zod validators
│   ├── tests/
│   │   ├── integration/    # API integration tests (supertest)
│   │   ├── unit/           # Service unit tests
│   │   └── fixtures/       # Test data factories
│   └── package.json
├── scripts/                # Automation scripts (14 total)
├── templates/              # Starter configs
├── docs/                   # Documentation
├── .claude/                # Claude Code configuration
│   ├── agents/             # 24 custom agents
│   ├── skills/             # 12 development skills
│   ├── commands/           # Slash commands
│   ├── hooks/              # Claude Code hooks (secret guard, prod-DB guard, reminders)
│   └── pipeline.config.json
├── CLAUDE.md               # Claude Code project instructions
└── README.md               # This file
```

## 24 Custom Agents

| Category | Count | Key Agents |
|----------|-------|------------|
| Engineering | 6 | backend-architect, rapid-prototyper, test-writer-fixer, error-boundary-architect, performance-benchmarker, infrastructure-maintainer |
| Schema & Database | 3 | schema-architect, migration-engineer, data-seeder |
| API Development | 3 | endpoint-generator, auth-guardian, openapi-documenter |
| Testing & QA | 1 | api-tester |
| DevOps | 1 | devops-automator |
| Product | 3 | sprint-prioritizer, feedback-synthesizer, project-shipper |
| Operations | 3 | analytics-reporter, legal-compliance-checker, studio-producer |
| Content & Docs | 2 | content-creator, brand-guardian |
| Meta | 2 | joker, studio-coach |

Full catalog: [`.claude/CUSTOM-AGENTS-GUIDE.md`](.claude/CUSTOM-AGENTS-GUIDE.md)

## 12 Development Skills

### Pipeline Skills (Phases 0-8)

| # | Skill | Purpose |
|---|-------|---------|
| 1 | schema-intake | OpenAPI parsing + build-spec.json generation |
| 2 | database-design | Drizzle schema generation from API spec |
| 3 | tdd-from-schema | Write failing integration tests before handlers |
| 4 | route-generation | Generate Hono handlers that pass the tests |
| 5 | api-testing-verification | Integration + contract + load tests |
| 6 | deployment-config-generator | Docker, wrangler.toml, CI/CD generation |

### API Development Skills

| # | Skill | Purpose |
|---|-------|---------|
| 7 | api-authentication | JWT, OAuth2, API keys, RBAC for Hono |
| 8 | api-validation | Zod schemas, request/response validation |
| 9 | database-migrations | Drizzle migration generation, rollback safety |
| 10 | api-documentation | OpenAPI 3.1 spec, Scalar UI, Postman export |
| 11 | api-performance | Query optimization, caching, connection pooling |
| 12 | api-security | Rate limiting, CORS, security headers, audit |

## Scripts

```bash
./scripts/setup-project.sh my-api --cloudflare  # Initialize project
./scripts/run-tests.sh --coverage               # Run tests
./scripts/check-types.sh                        # TypeScript check
./scripts/security-scan.sh                      # Security audit
./scripts/generate-migration.sh                 # Drizzle migration
./scripts/seed-database.sh                      # Seed database
./scripts/load-test.sh --vus 50 --duration 30s  # Load test
./scripts/generate-openapi-docs.sh              # OpenAPI docs
./scripts/generate-client.sh --spec docs/openapi.yaml  # Typed client
./scripts/verify-all.sh                         # Every local check in one run
node scripts/validate-pipeline-config.js        # pipeline.config.json vs schema
./scripts/check-doc-counts.sh                   # Doc counts vs disk
./scripts/check-prerequisites.sh                # Tooling report
node scripts/check-destructive-migrations.js    # Destructive-DDL guard
```

## Templates

| Directory | Contents |
|-----------|----------|
| `templates/shared/` | ESLint, Prettier, TypeScript, Vitest configs |
| `templates/cloudflare-workers/` | Wrangler config with Hyperdrive |
| `templates/node-server/` | Dockerfile + docker-compose with PostgreSQL |
| `templates/aws-lambda/` | SAM template, esbuild config, OIDC deploy workflow |
| `templates/railway/` | Railway config-as-code + Nixpacks build config |
| `templates/fly/` | Fly.io config (HTTP service, health check, autoscaling) |
| `templates/docker/` | Extended Docker with Redis + pgAdmin |
| `templates/multi-tenant/` | RLS policy template for tenant isolation (`--multi-tenant` flag) |

## Part of the PMDS Framework Series

Nerva is the backend counterpart in a family of Claude Code-integrated development frameworks:

| Project | Purpose | Repository |
|---------|---------|------------|
| **Aurelius** | Frontend development (React, Vue, Svelte) | [PMDevSolutions/Aurelius](https://github.com/PMDevSolutions/Aurelius) |
| **Nerva** | Backend/API development (Hono, Drizzle, PostgreSQL) | This repository |
| **Claudius** | Embeddable AI chat widget | [PMDevSolutions/Claudius](https://github.com/PMDevSolutions/Claudius) |
| **Flavian** | WordPress development template | [PMDevSolutions/Flavian](https://github.com/PMDevSolutions/Flavian) |

**Full-stack workflow:** Design in Figma &rarr; Build frontend with Aurelius &rarr; Generate backend with Nerva &rarr; Share typed API client

## Documentation

| Document | Location | Description |
|----------|----------|-------------|
| Quickstart | [`docs/onboarding/quickstart.md`](docs/onboarding/quickstart.md) | Get your first API running |
| Migrate from Express | [`docs/migration/from-express.md`](docs/migration/from-express.md) | Express → Hono cheat sheet and porting guide |
| Migrate from Fastify | [`docs/migration/from-fastify.md`](docs/migration/from-fastify.md) | Fastify → Hono cheat sheet and porting guide |
| Architecture | [`docs/onboarding/architecture.md`](docs/onboarding/architecture.md) | System architecture overview |
| Troubleshooting | [`docs/onboarding/troubleshooting.md`](docs/onboarding/troubleshooting.md) | Common issues and solutions |
| Pipeline guide | [`docs/schema-to-api/README.md`](docs/schema-to-api/README.md) | 10-phase pipeline deep dive |
| Aurelius pipeline | [`docs/schema-to-api/aurelius-pipeline.md`](docs/schema-to-api/aurelius-pipeline.md) | Generate a backend from an Aurelius frontend build-spec |
| API standards | [`docs/api-development/README.md`](docs/api-development/README.md) | TypeScript, Hono, testing conventions |
| Agent catalog | [`.claude/CUSTOM-AGENTS-GUIDE.md`](.claude/CUSTOM-AGENTS-GUIDE.md) | All 24 agents with use cases |
| Plugin reference | [`.claude/PLUGINS-REFERENCE.md`](.claude/PLUGINS-REFERENCE.md) | Plugin configuration and commands |

## Contributing

Contributions are welcome! Please read the [Contributing Guide](CONTRIBUTING.md) before submitting a pull request.

This project follows the [Contributor Covenant Code of Conduct](CODE_OF_CONDUCT.md).

## Contributors

Thanks to these wonderful people ([emoji key](https://allcontributors.org/en/reference/emoji-key/)):

<!-- ALL-CONTRIBUTORS-LIST:START - Do not remove or modify this section -->
<!-- prettier-ignore-start -->
<!-- markdownlint-disable -->
<table>
  <tbody>
    <tr>
      <td align="center" valign="top" width="14.28%"><a href="https://pmds.info/"><img src="https://avatars.githubusercontent.com/u/13412531?v=4?s=100" width="100px;" alt="PMullz"/><br /><sub><b>PMullz</b></sub></a><br /><a href="https://github.com/PMDevSolutions/Nerva/commits?author=PAMulligan" title="Code">💻</a> <a href="https://github.com/PMDevSolutions/Nerva/commits?author=PAMulligan" title="Documentation">📖</a> <a href="https://github.com/PMDevSolutions/Nerva/commits?author=PAMulligan" title="Tests">⚠️</a> <a href="#infra-PAMulligan" title="Infrastructure (Hosting, Build-Tools, etc)">🚇</a> <a href="https://github.com/PMDevSolutions/Nerva/pulls?q=is%3Apr+reviewed-by%3APAMulligan" title="Reviewed Pull Requests">👀</a> <a href="#ideas-PAMulligan" title="Ideas, Planning, & Feedback">🤔</a></td>
    </tr>
  </tbody>
</table>

<!-- markdownlint-restore -->
<!-- prettier-ignore-end -->

<!-- ALL-CONTRIBUTORS-LIST:END -->

This project follows the [all-contributors](https://allcontributors.org) specification. Contributions of any kind are welcome — see [how contributors are recognized](CONTRIBUTING.md#contributor-recognition).

## Support the Project

Nerva is free and open source. There's more on my [Patreon](https://www.patreon.com/PaulMakesThings?utm_source=github). The stories are free to read, and paying members get the prompt and the check behind each one.

Builder and Sponsor members also vote on what gets built next. See the [voting process](docs/community/patreon-voting.md).

## Security

To report a vulnerability, please see our [Security Policy](SECURITY.md).

## Credits

These agents in `.claude/agents/` are based on the agent definitions in [contains-studio/agents](https://github.com/contains-studio/agents) by Contains Studio, adapted for this project: `analytics-reporter`, `api-tester`, `backend-architect`, `brand-guardian`, `content-creator`, `devops-automator`, `feedback-synthesizer`, `infrastructure-maintainer`, `joker`, `legal-compliance-checker`, `performance-benchmarker`, `project-shipper`, `rapid-prototyper`, `sprint-prioritizer`, `studio-coach`, `studio-producer`, `test-writer-fixer`. Thanks to Contains Studio for sharing them.

## License

MIT — see [LICENSE](LICENSE) for details.
