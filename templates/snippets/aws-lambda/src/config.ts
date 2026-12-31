import { z } from 'zod';

const isProduction = process.env['NODE_ENV'] === 'production';

// The fallback for local development. It is public: every project Nerva
// generates has it here and in .env.example. Production therefore refuses it,
// so a deploy that copied .env.example cannot sign tokens with a known key.
const DEV_JWT_SECRET = 'dev-secret-change-me-in-production-min-32-chars';

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'production', 'test']).default('development'),
  PORT: z.coerce.number().int().positive().default(3000),
  DATABASE_URL: z.string().url(),
  JWT_SECRET: isProduction
    ? z
        .string()
        .min(32, 'JWT_SECRET must be at least 32 characters in production')
        .refine((value) => value !== DEV_JWT_SECRET, {
          message:
            'JWT_SECRET is still the public development default; set your own, for example with: openssl rand -hex 32',
        })
    : z.string().min(32).default(DEV_JWT_SECRET),
  LOG_LEVEL: z.enum(['debug', 'info', 'warn', 'error']).default(isProduction ? 'info' : 'debug'),
  APP_VERSION: z.string().default('unknown'),
  HEALTH_DB_TIMEOUT_MS: z.coerce.number().int().positive().default(2000),
});

export type Config = z.infer<typeof envSchema>;

export const config: Config = envSchema.parse(process.env);
