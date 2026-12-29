package app.maimoni.android

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import com.it_nomads.fluttersecurestorage.FlutterSecureStorage
import com.it_nomads.fluttersecurestorage.FlutterSecureStorageConfig
import com.it_nomads.fluttersecurestorage.SecurePreferencesCallback
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.suspendCoroutine
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

internal suspend fun <T> secureOperation(start: (SecurePreferencesCallback<T>) -> Unit): T? =
    suspendCoroutine { continuation ->
        start(object : SecurePreferencesCallback<T> {
            override fun onSuccess(result: T?) = continuation.resume(result)
            override fun onError(e: Exception) = continuation.resumeWithException(e)
        })
    }

private const val ALIAS = "maimoni.sessions"

private fun sessionKey(): SecretKey {
    val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
    val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        .build()
    return KeyGenerator.getInstance("AES", "AndroidKeyStore").apply { init(spec) }.generateKey()
}

private fun AtomicFile.write(bytes: ByteArray) {
    val stream = startWrite()
    try {
        stream.write(bytes)
        finishWrite(stream)
    } catch (e: Exception) {
        failWrite(stream)
        throw e
    }
}

internal data class Identity(
    val session: Session? = null,
    val local: Boolean = false,
    val revoked: List<String> = emptyList(),
)

// All operations are serialized by the owner. Only the opt-in local file is eligible for Android backup.
internal class Storage(private val context: Context) {
    private val privateDir = context.noBackupFilesDir
    private val credentials = AtomicFile(File(privateDir, "identity"))
    private val backed = File(context.filesDir, "local/budget.json")
    private val excluded = File(privateDir, "budget.json")
    val backup get() = backed.exists()
    private val localFile get() = AtomicFile(if (backup) backed else excluded)
    private val prefs = context.getSharedPreferences("native", Context.MODE_PRIVATE)

    private fun account(id: String): AtomicFile {
        val key = android.util.Base64.encodeToString(id.toByteArray(), android.util.Base64.NO_WRAP or android.util.Base64.URL_SAFE)
        return AtomicFile(File(privateDir, "account-$key.json"))
    }

    fun readIdentity(): Identity {
        if (!credentials.baseFile.exists()) {
            val flutter = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val restored = File(context.filesDir, "local/maimoni.sqlite").isFile
            return Identity(local = backup || flutter.getBoolean("flutter.local_mode", restored))
        }
        val bytes = credentials.readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, sessionKey(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        val json = JSONObject(String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8))
        val session = json.optJSONObject("session")?.let {
            Session(it.getString("id"), it.getString("token"), it.getString("name"), it.getString("email"), it.getBoolean("onboarded"), it.optBoolean("admin"))
        }
        val tokens = json.getJSONArray("revoked")
        return Identity(session, json.getBoolean("local"), List(tokens.length()) { tokens.getString(it) })
    }

    // Only the original installation can open these credentials. Never infer sign-in from
    // the SQLite owner alone: the cache can outlive an expired session.
    suspend fun restoreFlutterAccount(): Identity? {
        if (credentials.baseFile.exists() || !File(context.filesDir, "account/maimoni.sqlite").isFile) return null
        val secure = FlutterSecureStorage(context)
        val config = FlutterSecureStorageConfig(mapOf("resetOnError" to "false", "migrateOnAlgorithmChange" to "false"))
        suspend fun read(key: String): String? {
            val prefixed = secure.addPrefixToKey(key)
            if (!secure.containsKey(prefixed)) return null
            return secureOperation<String> { secure.read(prefixed, it) }?.takeIf { it.isNotBlank() }
        }
        val user = try {
            secureOperation<Void> { secure.initialize(config, it) }
            val id = read("session_user_id") ?: return null
            val token = read("session_token") ?: return null
            Session(id, token, "", "", read("session_onboarded") != "false")
        } catch (_: Exception) {
            return null
        }
        val copy = legacyAccount(context, user.id) ?: return null
        saveAccount(user.id, copy)
        val identity = Identity(session = user)
        save(identity)
        return identity
    }

    fun save(identity: Identity) {
        val json = JSONObject().put("local", identity.local).put("revoked", JSONArray(identity.revoked))
        identity.session?.let {
            json.put("session", JSONObject().put("id", it.id).put("token", it.token)
                .put("name", it.name).put("email", it.email).put("onboarded", it.onboarded).put("admin", it.admin))
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, sessionKey())
        credentials.write(cipher.iv + cipher.doFinal(json.toString().toByteArray()))
    }

    private fun hasLegacy() = !prefs.getBoolean("imported", false) &&
        listOf("local", "local-nobackup").any { File(context.filesDir, "$it/maimoni.sqlite").exists() }

    val hasLocal get() = localFile.baseFile.exists() || (hasLegacy() && runCatching {
        // An unreadable file still needs a confirmation before replacement.
        legacyLocal(context) != null
    }.getOrDefault(true))

    fun local(): Pair<Budget, Boolean>? {
        if (localFile.baseFile.exists()) {
            val data = JSONObject(String(localFile.readFully(), Charsets.UTF_8))
            return cachedBudget(data) to data.getBoolean("onboarded")
        }
        if (!hasLegacy()) return null
        val (budget, onboarded) = legacyLocal(context) ?: return null
        saveLocal(budget, onboarded)
        if (File(context.filesDir, "local/maimoni.sqlite").exists()) setBackup(true)
        return budget to onboarded
    }

    fun saveLocal(budget: Budget, onboarded: Boolean) {
        localFile.write(budget.cacheJson().put("onboarded", onboarded).toString().toByteArray())
    }

    fun setBackup(enabled: Boolean) {
        if (enabled == backup) return
        val target = if (enabled) backed else excluded
        target.parentFile?.mkdirs()
        check(localFile.baseFile.renameTo(target)) { "Não foi possível mover o arquivo de backup." }
    }

    fun forgetLocal() {
        prefs.edit().putBoolean("imported", true).commit()
        localFile.delete()
    }

    fun readAccount(id: String): SyncState? {
        val file = account(id)
        if (file.baseFile.exists()) return readSync(JSONObject(String(file.readFully(), Charsets.UTF_8)))
        if (prefs.getBoolean("read-$id", false)) return null
        return legacyAccount(context, id)
    }

    fun saveAccount(id: String, state: SyncState) {
        account(id).write(state.json().toString().toByteArray())
        if (!prefs.getBoolean("read-$id", false)) prefs.edit().putBoolean("read-$id", true).commit()
    }

    fun forgetAccount(id: String) = account(id).delete()
}
