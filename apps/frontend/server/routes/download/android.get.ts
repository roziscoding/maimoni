/** Resolve the latest APK on the server so the browser can follow a plain link. */
export default defineEventHandler(async (event) => {
  try {
    // The beta channel includes stable releases too.
    const { url } = await $fetch<{ url: string }>('/api/app/android/latest?channel=beta', { retry: 0 })
    // Resolve the signed URL without following the redirect or downloading the APK.
    const response = await $fetch.raw(url, { redirect: 'manual', retry: 0 })
    const location = response.headers.get('location')
    if (response.status === 302 && location?.startsWith('https://'))
      return sendRedirect(event, location)
  }
  catch {
    // Both release lookups fall back to the manual download below.
  }
  return sendRedirect(event, '/download?error=android')
})
