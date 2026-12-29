package app.maimoni.android

import android.content.ContextWrapper
import android.database.sqlite.SQLiteDatabase
import android.content.pm.PackageManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DeviceTest {
    private val app = InstrumentationRegistry.getInstrumentation().targetContext
    private val run = UUID.randomUUID().toString()
    private val root = File(app.cacheDir, run)
    private val context = object : ContextWrapper(app) {
        override fun getFilesDir() = File(root, "files").apply { mkdirs() }
        override fun getNoBackupFilesDir() = File(root, "private").apply { mkdirs() }
        override fun getSharedPreferences(name: String, mode: Int) = app.getSharedPreferences("$run-$name", mode)
    }
    private val budget = Budget(emptyList(), listOf(Item("Aluguel", 650.0)), listOf(UserCurrency("BRL", main = true)))

    @After
    fun cleanup() {
        root.deleteRecursively()
        app.deleteSharedPreferences("$run-native")
        app.deleteSharedPreferences("$run-FlutterSharedPreferences")
    }

    @Test
    fun restoresFlutterDatabaseAndKeepsTheNativeCopyAuthoritative() {
        // Drift v2 dump produced by LocalRepository.replaceAll with the shared export fixture.
        val file = File(context.filesDir, "local/maimoni.sqlite")
        file.parentFile!!.mkdirs()
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        SQLiteDatabase.openOrCreateDatabase(file, null).use { db ->
            assets.open("drift.sql").bufferedReader().useLines { lines -> lines.forEach { db.execSQL(it) } }
        }
        val original = file.readBytes()
        val storage = Storage(context)
        assertTrue(storage.readIdentity().local)
        val (imported, complete) = requireNotNull(storage.local())
        assertTrue(complete && storage.backup)
        assertEquals("EUR", imported.main)
        val month = imported.months.single()
        assertEquals(27, month.activeDay)
        assertEquals(6.2134, month.lockedRates.getValue("BRL"), 0.000001)
        assertEquals("Mercado", month.spends.first().note)
        assertEquals(imported.template.first().id, month.items.first().templateId)
        assertArrayEquals(original, file.readBytes())
        storage.saveLocal(budget, true)
        assertEquals(budget.template, Storage(context).local()!!.first.template)
        storage.forgetLocal()
        assertNull(Storage(context).local())
    }

    @Test
    fun restoreIncludesOnlyTheOptedInBudget() {
        val storage = Storage(context)
        storage.saveLocal(budget, true)
        val file = File(context.filesDir, "local/budget.json")
        assertFalse(file.exists())
        storage.setBackup(true)
        storage.save(Identity(Session("test", "device-test-token", "Teste", "test@example.org", true)))
        storage.saveAccount("test", SyncState(budget))
        assertEquals(listOf(file), context.filesDir.walkTopDown().filter { it.isFile }.toList())
        assertTrue(context.noBackupFilesDir.deleteRecursively())
        val restored = Storage(context)
        assertEquals(Identity(local = true), restored.readIdentity())
        assertEquals(budget.template, restored.local()!!.first.template)
        assertTrue(restored.local()!!.second)
        assertNull(restored.readAccount("test"))
        restored.setBackup(false)
        assertFalse(file.exists())
        assertEquals(budget.template, Storage(context).local()!!.first.template)
        restored.forgetLocal()
        assertNull(Storage(context).local())
    }

    @Test
    fun accountReopensOfflineWithItsQueueAndRatesOutsideBackup() {
        val storage = Storage(context)
        val info = RateInfo("frankfurter", java.time.Instant.now(), false)
        val initial = budget.copy(liveRates = mapOf("BRL" to mapOf("EUR" to 0.16)), rateInfo = mapOf("BRL" to info))
        val edited = initial.put(initial.template.single().copy(amount = 712.0))
        val state = SyncState(initial).change(edited)
        storage.saveAccount("first", state)
        assertTrue(context.filesDir.listFiles().orEmpty().isEmpty())
        assertNull(storage.readAccount("second"))
        val reopened = requireNotNull(Storage(context).readAccount("first"))
        assertEquals(info, reopened.budget.rateInfo["BRL"])
        assertEquals(0.16, reopened.budget.liveRates.getValue("BRL").getValue("EUR"), 0.00001)
        assertEquals(712.0, reopened.budget.template.single().amount)
        assertEquals(state.pending, reopened.pending)
        storage.forgetAccount("first")
        assertNull(Storage(context).readAccount("first"))
    }

    @Test
    fun keystoreRestoresSessionAndSignOutQueueAcrossReopens() {
        val user = Session("example", "device-test-token", "Teste", "test@example.org", true, admin = true)
        val saved = Identity(user, revoked = listOf("pending-test-token"))
        Storage(context).save(saved)
        assertEquals(saved, Storage(context).readIdentity())
        assertFalse(File(context.noBackupFilesDir, "identity").readText().contains(user.token))
        Storage(context).save(Identity())
        assertNull(Storage(context).readIdentity().session)
    }

    @Suppress("DEPRECATION")
    @Test
    fun nativeSignedArchiveMustBeNewerAndMatchThePackage() {
        val pm = app.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val archive = requireNotNull(pm.getPackageArchiveInfo(app.applicationInfo.sourceDir, flags or PackageManager.GET_ACTIVITIES))
        val current = pm.getPackageInfo(app.packageName, flags)
        val code = archive.versionCode.toLong()
        assertThrows(ApiException::class.java) { verifyUpdate(current, archive, code) }
        if (Build.VERSION.SDK_INT >= 28) current.longVersionCode = code - 1 else current.versionCode = code.toInt() - 1
        verifyUpdate(current, archive, code)
        assertThrows(ApiException::class.java) { verifyUpdate(current, archive, code + 1) }
        archive.packageName = "other.package"
        assertThrows(ApiException::class.java) { verifyUpdate(current, archive, code) }
    }
}
