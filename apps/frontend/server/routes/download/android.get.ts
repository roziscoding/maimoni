/** Resolve the latest APK on the server so the browser can follow a plain link. */
export default defineEventHandler(async (event) => {
  try {
    // The beta channel includes stable releases too.
    const { url } = await $fetch<{ url: string }>('/api/app/android/latest?channel=beta')
    return sendRedirect(event, url)
  }
  catch {
    return sendRedirect(event, '/download?error=android')
  }
})
