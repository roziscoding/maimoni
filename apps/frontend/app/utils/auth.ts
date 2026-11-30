import { apiKeyClient } from '@better-auth/api-key/client'
import { adminClient, inferAdditionalFields } from 'better-auth/client/plugins'
import { createAuthClient } from 'better-auth/vue'

/** Talks to Better Auth at `/api/auth` on the page's own origin, which the Nuxt server proxies to the backend. */
export const authClient = createAuthClient({
  // The fields the backend adds to the user, which the client can't read off the backend's types.
  plugins: [inferAdditionalFields({ user: { onboarded: { type: 'boolean' } } }), adminClient(), apiKeyClient()],
})

export type AuthSession = typeof authClient.$Infer.Session

/** Whether the user has the role the backend lets manage users. Roles are stored comma-separated. */
export function isAdmin(user: { role?: string | null } | null | undefined) {
  return user?.role?.split(',').includes('admin') ?? false
}

/**
 * Emails `email` the link to choose a new password, the same request as "Esqueceu a senha?". The
 * backend answers 204 whether or not the email has an account. Returns an error message, or `null`.
 */
export async function requestPasswordReset(email: string) {
  try {
    await $fetch('/api/password-reset', { method: 'POST', body: { email } })
    return null
  }
  catch (error) {
    return errorMessage(error)
  }
}

/** Where to go after sign in: the `redirect` query value when it is a path on this site, otherwise home. */
export function redirectTarget(value: unknown) {
  return typeof value === 'string' && value.startsWith('/') && !value.startsWith('//') && !value.startsWith('/login') ? value : '/'
}
