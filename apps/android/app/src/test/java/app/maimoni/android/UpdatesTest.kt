package app.maimoni.android

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class UpdatesTest {
    private val release = JSONObject()
        .put("version", "1.0.1")
        .put("versionCode", 10199)
        .put("url", "/api/app/android/releases/mobile-v1.0.1/apk")
        .put("prerelease", false)
        .put("sha256", JSONObject.NULL)

    @Test
    fun offersOnlyNewerBuilds() {
        assertNull(availableRelease(release, "stable", 10199))
        assertNull(availableRelease(release, "beta", 10201))
        assertEquals("1.0.1", availableRelease(release, "beta", 10190)?.version)
        assertEquals("1.0.1", availableRelease(release, "stable", 10190)?.version)
    }

    @Test
    fun filtersOutBetasOnStable() {
        release.put("prerelease", true)
        assertNull(availableRelease(release, "stable", 10100))
        assertEquals(10199L, availableRelease(release, "beta", 10100)?.code)
    }

    @Test
    fun onlyDownloadsFromTheReleaseEndpoint() {
        release.put("url", "https://example.org/maimoni.apk")
        assertThrows(IllegalArgumentException::class.java) { availableRelease(release, "beta", 10100) }
    }
}
