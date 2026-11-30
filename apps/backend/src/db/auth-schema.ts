import { boolean, index, integer, pgTable, text, timestamp, uuid } from 'drizzle-orm/pg-core'

/*
 * Better Auth tables. Property names are the field names Better Auth expects (see `getAuthTables`
 * from `better-auth/db`); column names follow the snake_case used everywhere else.
 */

const timestamps = {
  createdAt: timestamp('created_at', { withTimezone: true }).notNull().defaultNow(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow().$onUpdate(() => new Date()),
}

export const user = pgTable('user', {
  id: uuid('id').primaryKey().defaultRandom(),
  name: text('name').notNull(),
  email: text('email').notNull().unique(),
  emailVerified: boolean('email_verified').notNull().default(false),
  image: text('image'),
  /** Whether the user went through the first-run setup, or skipped it. */
  onboarded: boolean('onboarded').notNull().default(false),
  /** Comma-separated roles from the admin plugin; only `admin` can manage users. */
  role: text('role').notNull().default('user'),
  banned: boolean('banned').notNull().default(false),
  banReason: text('ban_reason'),
  /** When a temporary ban ends; `null` for a permanent one. */
  banExpires: timestamp('ban_expires', { withTimezone: true }),
  ...timestamps,
})

export const session = pgTable('session', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id').notNull().references(() => user.id, { onDelete: 'cascade' }),
  token: text('token').notNull().unique(),
  expiresAt: timestamp('expires_at', { withTimezone: true }).notNull(),
  ipAddress: text('ip_address'),
  userAgent: text('user_agent'),
  /** Admin plugin field for impersonation sessions, which no role is allowed to start. */
  impersonatedBy: uuid('impersonated_by').references(() => user.id, { onDelete: 'set null' }),
  ...timestamps,
}, table => [index('session_user_id').on(table.userId)])

export const account = pgTable('account', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id').notNull().references(() => user.id, { onDelete: 'cascade' }),
  accountId: text('account_id').notNull(),
  providerId: text('provider_id').notNull(),
  accessToken: text('access_token'),
  refreshToken: text('refresh_token'),
  idToken: text('id_token'),
  accessTokenExpiresAt: timestamp('access_token_expires_at', { withTimezone: true }),
  refreshTokenExpiresAt: timestamp('refresh_token_expires_at', { withTimezone: true }),
  scope: text('scope'),
  /** Password hash, on `credential` accounts only. */
  password: text('password'),
  ...timestamps,
}, table => [index('account_user_id').on(table.userId)])

export const verification = pgTable('verification', {
  id: uuid('id').primaryKey().defaultRandom(),
  identifier: text('identifier').notNull(),
  value: text('value').notNull(),
  expiresAt: timestamp('expires_at', { withTimezone: true }).notNull(),
  ...timestamps,
}, table => [index('verification_identifier').on(table.identifier)])

export const passkey = pgTable('passkey', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id').notNull().references(() => user.id, { onDelete: 'cascade' }),
  name: text('name'),
  publicKey: text('public_key').notNull(),
  credentialID: text('credential_id').notNull(),
  counter: integer('counter').notNull(),
  deviceType: text('device_type').notNull(),
  backedUp: boolean('backed_up').notNull(),
  transports: text('transports'),
  aaguid: text('aaguid'),
  createdAt: timestamp('created_at', { withTimezone: true }).defaultNow(),
}, table => [index('passkey_user_id').on(table.userId), index('passkey_credential_id').on(table.credentialID)])

/** API keys from the api-key plugin. `key` holds the hash; `start` keeps the first characters to tell keys apart. */
export const apikey = pgTable('api_key', {
  id: uuid('id').primaryKey().defaultRandom(),
  configId: text('config_id').notNull().default('default'),
  name: text('name'),
  start: text('start'),
  /** The user who owns the key. */
  referenceId: uuid('reference_id').notNull().references(() => user.id, { onDelete: 'cascade' }),
  prefix: text('prefix'),
  key: text('key').notNull(),
  refillInterval: integer('refill_interval'),
  refillAmount: integer('refill_amount'),
  lastRefillAt: timestamp('last_refill_at', { withTimezone: true }),
  enabled: boolean('enabled').notNull().default(true),
  rateLimitEnabled: boolean('rate_limit_enabled').notNull().default(true),
  rateLimitTimeWindow: integer('rate_limit_time_window'),
  rateLimitMax: integer('rate_limit_max'),
  requestCount: integer('request_count').notNull().default(0),
  remaining: integer('remaining'),
  lastRequest: timestamp('last_request', { withTimezone: true }),
  expiresAt: timestamp('expires_at', { withTimezone: true }),
  permissions: text('permissions'),
  metadata: text('metadata'),
  ...timestamps,
}, table => [index('api_key_config_id').on(table.configId), index('api_key_reference_id').on(table.referenceId), index('api_key_key').on(table.key)])
