/** Pages that work without a session. */
const PUBLIC_ROUTES = new Set(['index', 'download', 'forgot-password', 'reset-password', 'privacy'])

/** The first-run setup, which a user sees until they finish or skip it. */
const ONBOARDING_PATH = '/app/onboarding'

/**
 * Sends signed out visitors to `/login` (keeping where they were going) and signed in ones away from it.
 * A signed in user who hasn't been through the first-run setup is held on it, and one who has is kept off it.
 */
export default defineNuxtRouteMiddleware(async (to) => {
  // Preserve bookmarks from before the landing page occupied the root.
  if (/^\/(months|settings|template|admin|onboarding)(\/|$)/.test(to.path))
    return navigateTo(`/app${to.fullPath}`, { replace: true })
  // Previously installed home screen shortcuts still launch at /.
  if (to.name === 'index' && ('view' in to.query || 'mes' in to.query || window.matchMedia('(display-mode: standalone)').matches))
    return navigateTo({ path: '/app', query: to.query, hash: to.hash }, { replace: true })
  if (typeof to.name === 'string' && PUBLIC_ROUTES.has(to.name))
    return

  const { session, load } = useAuth()
  const current = session.value === undefined ? await load() : session.value

  if (to.name === 'login')
    return current ? navigateTo(redirectTarget(to.query.redirect)) : undefined
  if (!current)
    return navigateTo({ path: '/login', query: to.fullPath === '/app' ? undefined : { redirect: to.fullPath } })
  if (!current.user.onboarded && to.name !== 'app-onboarding')
    return navigateTo(ONBOARDING_PATH)
  if (current.user.onboarded && to.name === 'app-onboarding')
    return navigateTo('/app')
  // The backend refuses the admin endpoints anyway; this keeps other users off a page that can't load.
  if (typeof to.name === 'string' && to.name.startsWith('app-admin-') && !isAdmin(current.user))
    return navigateTo('/app')
})
