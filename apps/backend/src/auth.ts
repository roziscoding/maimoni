import type { BetterAuthOptions } from 'better-auth'
import type { Database } from './db'
import type { MailService } from './services/mail'
import process from 'node:process'
import { apiKey } from '@better-auth/api-key'
import { passkey } from '@better-auth/passkey'
import { betterAuth } from 'better-auth'
import { drizzleAdapter } from 'better-auth/adapters/drizzle'
import { APIError } from 'better-auth/api'
import { admin, bearer } from 'better-auth/plugins'
import { createAccessControl } from 'better-auth/plugins/access'
import { defaultStatements } from 'better-auth/plugins/admin/access'
import { eq } from 'drizzle-orm'
import { createMiddleware } from 'hono/factory'
import { schema } from './db'
import { passwordResetMail, welcomeMail } from './emails'
import { appLinksFromEnv, passkeyOrigins } from './lib/app-links'
import { appleClientSecret } from './lib/apple'
import { log } from './lib/log'
import { createMailService } from './services/mail'

export interface AuthOptions {
  db: Database
  /** Public URL the app is served from, e.g. `https://maimoni.example.com`. Defaults to `BETTER_AUTH_URL`. */
  baseURL?: string
  /** Signs cookies and tokens. Defaults to `BETTER_AUTH_SECRET`. */
  secret?: string
  /** Extra origins allowed to call the auth endpoints. Defaults to the comma-separated `BETTER_AUTH_TRUSTED_ORIGINS`. */
  trustedOrigins?: string[]
  /** Sends the password reset email. Defaults to Resend with `RESEND_API_KEY` and `RESEND_FROM`. */
  mail?: MailService
  env?: Record<string, string | undefined>
}

/** Frontend page the reset link lands on, with `?token=` or `?error=INVALID_TOKEN`. */
export const RESET_PASSWORD_PATH = '/reset-password'

const RESET_TOKEN_TTL_SECONDS = 60 * 60

/** Starts every API key, so one pasted somewhere it shouldn't be is recognizable. */
export const API_KEY_PREFIX = 'maimoni_'

/**
 * The email with a password reset link. A user with no way to sign in yet (no password, Google or
 * Apple account) is one an admin created without a password, so the link is their first access and
 * the email welcomes them instead. Its link lands on the page with `?welcome=1`, which Better Auth
 * keeps when it adds the token, so the page greets them too.
 */
async function resetLinkMail(db: Database, user: { id: string, email: string, name: string }, url: string) {
  const [account] = await db.select({ id: schema.account.id }).from(schema.account).where(eq(schema.account.userId, user.id)).limit(1)
  if (account)
    return passwordResetMail({ to: user.email, url, expiresIn: RESET_TOKEN_TTL_SECONDS })
  const link = new URL(url)
  link.searchParams.set('callbackURL', `${RESET_PASSWORD_PATH}?welcome=1`)
  return welcomeMail({ to: user.email, url: link.toString(), expiresIn: RESET_TOKEN_TTL_SECONDS, name: user.name })
}

const ac = createAccessControl(defaultStatements)

/**
 * Roles of the admin plugin. `admin` gets only the basic user management the web offers (list,
 * create, ban, delete, change role): no passwords, impersonation or session handling. Password
 * resets go through the emailed link, like a user asking for one.
 * Everyone else is `user`, with no admin permission.
 */
const roles = {
  admin: ac.newRole({ user: ['list', 'create', 'ban', 'delete', 'set-role'], session: [] }),
  user: ac.newRole({ user: [], session: [] }),
}

function list(value: string | undefined) {
  return value?.split(',').map(item => item.trim()).filter(Boolean) ?? []
}

/** Social providers whose credentials are present in the environment. */
function socialProviders(env: Record<string, string | undefined>, disableSignUp: boolean): BetterAuthOptions['socialProviders'] {
  const providers: NonNullable<BetterAuthOptions['socialProviders']> = {}
  if (env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET) {
    providers.google = {
      // The web client comes first: the redirect flow uses it. The iOS client is only an extra
      // audience for ID tokens the app gets from Google's iOS SDK.
      clientId: env.GOOGLE_IOS_CLIENT_ID ? [env.GOOGLE_CLIENT_ID, env.GOOGLE_IOS_CLIENT_ID] : env.GOOGLE_CLIENT_ID,
      clientSecret: env.GOOGLE_CLIENT_SECRET,
      disableSignUp,
    }
  }
  const { APPLE_CLIENT_ID: clientId, APPLE_TEAM_ID: teamId, APPLE_KEY_ID: keyId, APPLE_PRIVATE_KEY: privateKey } = env
  if (clientId && teamId && keyId && privateKey) {
    // Better Auth calls this once, when it starts. The secret lasts 180 days, so a process
    // that runs longer than that without a restart loses Apple sign in.
    providers.apple = async () => {
      const clientSecret = await appleClientSecret({ clientId, teamId, keyId, privateKey }).catch((error) => {
        log.withError(error).error('APPLE_PRIVATE_KEY could not sign a client secret, Apple sign in is off')
        return null
      })
      return {
        enabled: clientSecret !== null,
        clientId,
        clientSecret: clientSecret ?? '',
        // Native sign in on iOS sends an ID token issued to the bundle ID rather than the service ID.
        appBundleIdentifier: env.APPLE_APP_BUNDLE_IDENTIFIER || undefined,
        disableSignUp,
      }
    }
  }
  return providers
}

/**
 * Sign up is disabled everywhere unless `AUTH_SIGNUP_ENABLED` is `true`; otherwise an admin creates
 * users from the web. Google and Apple sign in link to an existing user with the same
 * email, as long as its `email_verified` is true.
 */
export function createAuth({ db, baseURL, secret, trustedOrigins, mail, env = process.env }: AuthOptions) {
  const mailer = mail ?? createMailService({ apiKey: env.RESEND_API_KEY, from: env.RESEND_FROM })
  const disableSignUp = env.AUTH_SIGNUP_ENABLED?.trim().toLowerCase() !== 'true'
  // compose.yaml passes unset optional variables as empty strings, hence `||`.
  const passkeyOrigin = baseURL || env.BETTER_AUTH_URL
  return betterAuth({
    baseURL: baseURL ?? env.BETTER_AUTH_URL,
    basePath: '/api/auth',
    secret: secret ?? env.BETTER_AUTH_SECRET,
    trustedOrigins: [...(trustedOrigins ?? list(env.BETTER_AUTH_TRUSTED_ORIGINS)), 'https://appleid.apple.com'],
    database: drizzleAdapter(db, { provider: 'pg', schema }),
    advanced: {
      database: { generateId: 'uuid' },
      // The rate limit counts per client address, read from X-Forwarded-For. Without trusted
      // proxies Better Auth accepts only a header with a single address, which the client can
      // write itself if the proxy passes it along. With them it takes the last address that isn't
      // one of the proxies, which is the one the reverse proxy saw.
      ipAddress: { trustedProxies: list(env.AUTH_TRUSTED_PROXIES) },
    },
    emailAndPassword: {
      enabled: true,
      disableSignUp,
      resetPasswordTokenExpiresIn: RESET_TOKEN_TTL_SECONDS,
      revokeSessionsOnPasswordReset: true,
      // Not awaited: waiting for Resend would make requests for existing emails slower than for unknown ones.
      sendResetPassword: async ({ user, url }) => {
        void resetLinkMail(db, user, url).then(mailer.send, error => log.withError(error).error('rendering the password reset email failed'))
      },
      // Opening the emailed link proves the email is theirs, which lets Google and Apple sign in link to the user.
      onPasswordReset: async ({ user }) => {
        if (!user.emailVerified)
          await db.update(schema.user).set({ emailVerified: true }).where(eq(schema.user.id, user.id))
      },
    },
    socialProviders: socialProviders(env, disableSignUp),
    account: { accountLinking: { enabled: true, trustedProviders: ['google', 'apple'] } },
    // The client sets it through `update-user` once the first-run setup is finished or skipped.
    user: { additionalFields: { onboarded: { type: 'boolean', defaultValue: false } } },
    plugins: [
      passkey({
        rpName: 'maimoni',
        rpID: env.PASSKEY_RP_ID || (passkeyOrigin ? new URL(passkeyOrigin).hostname : undefined),
        origin: passkeyOrigins(passkeyOrigin, appLinksFromEnv(env)),
      }),
      // Lets the mobile app send `Authorization: Bearer <token>` instead of cookies.
      bearer(),
      // The first admin gets the role by hand, in the `user` table; admins give it to others on the web.
      admin({ ac, roles, defaultRole: 'user', adminRoles: ['admin'], bannedUserMessage: 'Sua conta foi bloqueada.' }),
      // Users create keys on the web to call the API from scripts, sending `x-api-key: <key>`. A
      // key acts as a session of its owner, with full access to their data.
      apiKey({
        defaultPrefix: API_KEY_PREFIX,
        requireName: true,
        enableSessionForAPIKeys: true,
        // What the web shows to tell keys apart. The default 6 characters don't get past the prefix.
        startingCharactersConfig: { charactersLength: API_KEY_PREFIX.length + 4 },
        // The plugin's default is 10 requests a day per key.
        rateLimit: { enabled: false },
      }),
    ],
    telemetry: { enabled: false },
  })
}

export type Auth = ReturnType<typeof createAuth>
export type User = Auth['$Infer']['Session']['user']
export type Session = Auth['$Infer']['Session']['session']

export interface AuthEnv {
  Variables: {
    user: User
    session: Session
  }
}

/**
 * Answers 401 without a valid session; otherwise exposes `user` and `session` on the context. An
 * unknown, expired or disabled API key makes `getSession` throw rather than return `null`.
 */
export function requireSession(auth: Auth) {
  return createMiddleware<AuthEnv>(async (c, next) => {
    const result = await auth.api.getSession({ headers: c.req.raw.headers }).catch((error: unknown) => {
      if (error instanceof APIError)
        return null
      throw error
    })
    if (!result)
      return c.json({ error: 'Unauthorized' }, 401)
    c.set('user', result.user)
    c.set('session', result.session)
    await next()
  })
}
