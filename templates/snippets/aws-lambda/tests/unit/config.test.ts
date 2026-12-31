import { afterEach, describe, expect, it, vi } from 'vitest';

// The fallback secret is public: every project Nerva generates has it in
// src/config.ts and in .env.example. It is fine for local development and must
// never be accepted in production, where it would let anyone forge tokens.
const DEV_DEFAULT = 'dev-secret-change-me-in-production-min-32-chars';
const REAL_SECRET = 'b7c1f0a94e2d4c5f8a61d3e09b7f2c4a6d8e1f30';

// src/config.ts parses process.env when it is first imported, so each case
// sets the environment and then loads a fresh copy of the module.
async function loadConfig(env: Record<string, string | undefined>) {
  vi.resetModules();
  for (const [key, value] of Object.entries(env)) vi.stubEnv(key, value);
  return import('../../src/config.js');
}

afterEach(() => {
  vi.unstubAllEnvs();
});

describe('JWT_SECRET', () => {
  it('rejects the public development default in production', async () => {
    await expect(loadConfig({ NODE_ENV: 'production', JWT_SECRET: DEV_DEFAULT })).rejects.toThrow(
      /JWT_SECRET/,
    );
  });

  it('rejects a missing secret in production', async () => {
    await expect(loadConfig({ NODE_ENV: 'production', JWT_SECRET: undefined })).rejects.toThrow(
      /JWT_SECRET/,
    );
  });

  it('rejects a short secret in production', async () => {
    await expect(loadConfig({ NODE_ENV: 'production', JWT_SECRET: 'too-short' })).rejects.toThrow(
      /JWT_SECRET/,
    );
  });

  it('accepts a real secret in production', async () => {
    const { config } = await loadConfig({ NODE_ENV: 'production', JWT_SECRET: REAL_SECRET });
    expect(config.JWT_SECRET).toBe(REAL_SECRET);
  });

  it('falls back to the development default outside production', async () => {
    const { config } = await loadConfig({ NODE_ENV: 'development', JWT_SECRET: undefined });
    expect(config.JWT_SECRET).toBe(DEV_DEFAULT);
  });
});
