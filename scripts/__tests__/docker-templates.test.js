/**
 * Guards for the Docker files Nerva ships: the image templates, the compose
 * files, the blog example and the devcontainer.
 *
 * These are static checks on the files themselves. They keep the three
 * Dockerfile copies identical and stop a floating tag, an unpinned pnpm or a
 * port published on every interface from coming back. Whether an image really
 * builds from a clean clone is checked by the `docker-build` job in
 * .github/workflows/ci.yml, which needs a Docker daemon.
 */
import { describe, it, expect } from "vitest";
import { existsSync, readdirSync, readFileSync } from "fs";
import { join } from "path";
import { REPO_ROOT } from "./helpers.js";

const read = (rel) => readFileSync(join(REPO_ROOT, rel), "utf-8");

// Every directory that holds a copy of the production Dockerfile.
const IMAGE_DIRS = ["templates/node-server", "templates/docker", "examples/blog-api-node/api"];
const COMPOSE_FILES = [
  "templates/node-server/docker-compose.yml",
  "templates/docker/docker-compose.yml",
  "templates/aws-lambda/docker-compose.yml",
  "examples/blog-api-node/api/docker-compose.yml",
];

const DIGEST = "@sha256:[0-9a-f]{64}";

describe("production Dockerfile", () => {
  const canonical = read("templates/node-server/Dockerfile");
  const lines = canonical.split("\n");

  it.each(IMAGE_DIRS)("%s/Dockerfile is the same file as templates/node-server/Dockerfile", (dir) => {
    expect(read(`${dir}/Dockerfile`)).toBe(canonical);
  });

  it("pins the BuildKit frontend to a minor version", () => {
    expect(lines[0]).toMatch(/^# syntax=docker\/dockerfile:1\.\d+$/);
  });

  it("builds both stages from one base image pinned by exact version and digest", () => {
    const from = lines.filter((l) => l.startsWith("FROM "));
    expect(from).toHaveLength(2);
    const pinned = new RegExp(`^FROM node:\\d+\\.\\d+\\.\\d+-alpine\\d+\\.\\d+${DIGEST} AS (build|production)$`);
    for (const l of from) expect(l).toMatch(pinned);
    const image = (l) => l.split(" ")[1];
    expect(image(from[0])).toBe(image(from[1]));
  });

  it("installs the pnpm named in package.json and never downloads pnpm@latest", () => {
    // Comments may name pnpm@latest (to say why not); instructions may not.
    const instructions = lines.filter((l) => !l.startsWith("#")).join("\n");
    expect(instructions).not.toContain("pnpm@latest");
    expect(instructions).not.toContain("corepack prepare");
    expect(canonical).toMatch(/^RUN corepack enable && corepack install$/m);
  });

  it("copies package.json before corepack install, which reads packageManager from it", () => {
    const copy = lines.findIndex((l) => l.startsWith("COPY package.json "));
    const corepack = lines.findIndex((l) => l.includes("corepack install"));
    expect(copy).toBeGreaterThan(-1);
    expect(corepack).toBeGreaterThan(copy);
  });

  it("copies pnpm-workspace.yaml, where the scaffolder puts the build-script allowlist", () => {
    // The trailing * keeps the COPY valid for a project that has no such file.
    expect(canonical).toMatch(/^COPY package\.json pnpm-lock\.yaml pnpm-workspace\.yaml\* \.\/$/m);
  });

  it("creates src/db/migrations before the build, since git does not keep empty directories", () => {
    const mkdir = lines.findIndex((l) => l === "RUN mkdir -p src/db/migrations");
    const build = lines.findIndex((l) => l === "RUN pnpm run build");
    expect(mkdir).toBeGreaterThan(-1);
    expect(build).toBeGreaterThan(mkdir);
  });

  it("keeps pnpm and corepack out of the production stage", () => {
    const production = canonical.slice(canonical.indexOf(" AS production"));
    expect(production).not.toMatch(/corepack|pnpm (install|add)/);
    expect(production).toMatch(/^USER appuser$/m);
  });

  it.each(IMAGE_DIRS)("%s has a .dockerignore that keeps secrets and local build output out of the context", (dir) => {
    const rel = `${dir}/.dockerignore`;
    expect(existsSync(join(REPO_ROOT, rel)), rel).toBe(true);
    const entries = read(rel).split("\n").map((l) => l.trim());
    for (const e of ["node_modules", ".git", ".env", ".env.*", "dist", "coverage"]) {
      expect(entries, `${rel}: ${e}`).toContain(e);
    }
    expect(read(rel)).toBe(read("templates/node-server/.dockerignore"));
  });
});

describe("compose files", () => {
  it.each(COMPOSE_FILES)("%s pins every image to at least a minor version", (rel) => {
    const images = [...read(rel).matchAll(/^\s+image:\s*(\S+)\s*$/gm)].map((m) => m[1]);
    for (const image of images) {
      if (image.endsWith(":local")) continue; // the tag compose gives the image it builds itself
      const tag = image.split(":")[1] ?? "";
      expect(tag, `${rel}: ${image}`).toMatch(/^\d+\.\d+/);
    }
  });

  it.each(COMPOSE_FILES)("%s publishes ports on 127.0.0.1 only", (rel) => {
    const text = read(rel);
    const ports = [];
    let inPorts = false;
    for (const line of text.split("\n")) {
      if (/^\s+ports:\s*$/.test(line)) inPorts = true;
      else if (inPorts && /^\s+-\s+/.test(line)) ports.push(line.trim().replace(/^-\s+/, "").replace(/['"]/g, ""));
      else inPorts = false;
    }
    expect(ports.length, `${rel}: no published ports found`).toBeGreaterThan(0);
    for (const p of ports) expect(p, `${rel}: ${p}`).toMatch(/^127\.0\.0\.1:/);
  });
});

describe("devcontainer", () => {
  it("pins the base image by exact tag and digest", () => {
    const from = read(".devcontainer/Dockerfile").split("\n").filter((l) => l.startsWith("FROM "));
    expect(from).toHaveLength(1);
    expect(from[0]).toMatch(
      new RegExp(`^FROM mcr\\.microsoft\\.com/devcontainers/javascript-node:\\d+\\.\\d+\\.\\d+-22${DIGEST}$`),
    );
  });

  it("installs from the lockfile without rewriting it", () => {
    const config = JSON.parse(read(".devcontainer/devcontainer.json"));
    expect(config.postCreateCommand).toBe("pnpm install --frozen-lockfile");
  });
});

describe("source the image compiles and runs", () => {
  // The Node target is built with tsc and started with `node dist/index.js`.
  // tsc leaves import paths as written and Node's ESM loader does not guess
  // extensions, so a relative import without ".js" builds and type-checks but
  // crashes the container on start with ERR_MODULE_NOT_FOUND.
  const walk = (dir) =>
    readdirSync(join(REPO_ROOT, dir), { withFileTypes: true }).flatMap((e) =>
      e.isDirectory() ? walk(`${dir}/${e.name}`) : e.name.endsWith(".ts") ? [`${dir}/${e.name}`] : [],
    );
  const files = [...walk("templates/snippets/node/src"), ...walk("templates/snippets/shared/src")];

  it("finds the Node and shared source snippets", () => {
    expect(files).toContain("templates/snippets/node/src/index.ts");
    expect(files.length).toBeGreaterThan(5);
  });

  it.each(files)("%s writes every relative import with a .js extension", (rel) => {
    const code = read(rel)
      .split("\n")
      .filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l)); // skip comment lines
    const specifiers = code.flatMap((l) => [...l.matchAll(/\bfrom\s+['"](\.{1,2}\/[^'"]+)['"]/g)].map((m) => m[1]));
    for (const spec of specifiers) expect(spec, `${rel}: ${spec}`).toMatch(/\.js$/);
  });
});

describe("generated config", () => {
  // The Node and Lambda targets ship the same src/config.ts and the same test
  // for it. Both must refuse the public development JWT secret in production
  // (.env.example carries that value, and it is long enough to pass a length
  // check).
  const pairs = [
    ["templates/snippets/node/src/config.ts", "templates/snippets/aws-lambda/src/config.ts"],
    ["templates/snippets/node/tests/unit/config.test.ts", "templates/snippets/aws-lambda/tests/unit/config.test.ts"],
  ];

  it.each(pairs)("%s and %s are the same file", (a, b) => {
    expect(read(b)).toBe(read(a));
  });

  it("refuses the development default by name when NODE_ENV is production", () => {
    const config = read("templates/snippets/node/src/config.ts");
    expect(config).toMatch(/const DEV_JWT_SECRET = '[^']{32,}';/);
    expect(config).toMatch(/\.refine\(\(value\) => value !== DEV_JWT_SECRET/);
    expect(config).toMatch(/\.default\(DEV_JWT_SECRET\)/);
  });

  it("ships a test that loads the config in production with the default and expects a failure", () => {
    const test = read("templates/snippets/node/tests/unit/config.test.ts");
    expect(test).toContain("rejects the public development default in production");
    expect(test).toContain("../../src/config.js");
  });
});
