package app.maimoni.android

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

private const val CHANNEL = "update_channel"
private val installable = !BuildConfig.DEBUG && BuildConfig.APPLICATION_ID == "ninja.roz.maimoni"
private val downloads by lazy { OkHttpClient.Builder().followSslRedirects(false).build() }

internal data class Release(
    val version: String,
    val code: Long,
    val path: String,
    val notes: String?,
    val digest: String?,
)

private fun Context.updateChannel(): String {
    val default = if (BuildConfig.VERSION_CODE % 100 == 99) "stable" else "beta"
    val flutter = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    val previous = flutter.getString("flutter.$CHANNEL", null)
    val selected = getSharedPreferences("updates", Context.MODE_PRIVATE).getString(CHANNEL, previous)
    return selected?.takeIf { it == "stable" || it == "beta" } ?: default
}

private suspend fun latest(channel: String): Release? {
    val data = try {
        Http().request("GET", "/app/android/latest?channel=$channel").data as JSONObject
    } catch (error: ApiException) {
        if (error.status == 404) return null
        throw error
    }
    return availableRelease(data, channel, BuildConfig.VERSION_CODE)
}

internal fun availableRelease(data: JSONObject, channel: String, installed: Int): Release? {
    val code = data.getLong("versionCode")
    if (code <= installed || channel == "stable" && data.optBoolean("prerelease")) return null
    val path = data.getString("url")
    require(Regex("""/api/app/android/releases/mobile-v[\w.-]+/apk""").matches(path))
    return Release(data.getString("version"), code, path, data.stringOrNull("notes"), data.stringOrNull("sha256"))
}

// The Flutter APK shares this package and signing key. Only offer the native app to the installer.
@Suppress("DEPRECATION")
private fun Context.verifyApk(file: File, code: Long) {
    val modern = Build.VERSION.SDK_INT >= 28
    val certs = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    val archive = packageManager.getPackageArchiveInfo(file.path, certs or PackageManager.GET_ACTIVITIES)
    val current = packageManager.getPackageInfo(packageName, certs)
    verifyUpdate(current, archive, code)
}

@Suppress("DEPRECATION")
internal fun verifyUpdate(current: PackageInfo, archive: PackageInfo?, code: Long) {
    val modern = Build.VERSION.SDK_INT >= 28
    fun PackageInfo.signers() = if (modern) signingInfo?.apkContentsSigners?.toSet() else signatures?.toSet()
    fun PackageInfo.version() = if (modern) longVersionCode else versionCode.toLong()
    val native = archive?.activities.orEmpty().any { it.name == MainActivity::class.java.name }
    val signers = archive?.signers()
    if (!native || archive == null || archive.packageName != current.packageName || archive.version() != code ||
        archive.version() <= current.version() || signers.isNullOrEmpty() || signers != current.signers()
    ) throw ApiException("Este arquivo não é uma atualização compatível com o aplicativo instalado.")
}

private suspend fun Context.download(release: Release, progress: (Int) -> Unit): File = withContext(Dispatchers.IO) {
    val target = File(cacheDir, "updates").apply { mkdirs() }
    val apk = File.createTempFile("maimoni-", ".apk", target)
    try {
        val digest = MessageDigest.getInstance("SHA-256")
        val request = Request.Builder().url(SERVER_URL + release.path).build()
        downloads.newCall(request).execute().use { response ->
            check(response.isSuccessful)
            val body = checkNotNull(response.body)
            val total = body.contentLength()
            val input = body.byteStream()
            val buffer = ByteArray(65536)
            var size = 0L
            apk.outputStream().use { output ->
                while (true) {
                    ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                    output.write(buffer, 0, count)
                    size += count
                    if (total > 0) progress((size * 100 / total).toInt())
                }
            }
        }
        if (release.digest != null && !digest.digest().joinToString("") { "%02x".format(it) }.equals(release.digest, true)) {
            throw ApiException("O arquivo baixado não confere com a versão publicada.")
        }
        verifyApk(apk, release.code)
        apk
    } catch (failure: Exception) {
        apk.delete()
        throw failure
    }
}

@Composable
internal fun UpdateNotice(onOpen: () -> Unit) {
    if (!installable) return
    val context = LocalContext.current
    val host = remember { SnackbarHostState() }
    var checked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (checked) return@LaunchedEffect
        val release = try {
            latest(context.updateChannel())
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            null
        }
        checked = true
        if (release != null && host.showSnackbar(
                "Versão ${release.version} disponível", "Ver", duration = SnackbarDuration.Long,
            ) == SnackbarResult.ActionPerformed
        ) onOpen()
    }
    SnackbarHost(host)
}

@Composable
internal fun Updates() {
    val context = LocalContext.current
    var channel by remember { mutableStateOf(context.updateChannel()) }
    var release by remember { mutableStateOf<Release?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf<Int?>(null) }
    var checking by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(channel, attempt) {
        checking = true
        release = null
        message = null
        try {
            release = latest(channel)
            if (release == null) message = "Nenhuma atualização disponível."
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            message = "Não foi possível procurar atualizações."
        } finally {
            checking = false
        }
    }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Atualizações", style = MaterialTheme.typography.titleMedium)
        Text("Versão ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            for (entry in listOf("stable", "beta")) {
                FilterChip(
                    selected = channel == entry, enabled = progress == null,
                    onClick = {
                        channel = entry
                        context.getSharedPreferences("updates", Context.MODE_PRIVATE).edit().putString(CHANNEL, entry).apply()
                    },
                    label = { Text(if (entry == "stable") "Estável" else "Beta") },
                )
            }
        }
        Text(
            if (channel == "stable") "Recebe só as versões estáveis." else "Recebe versões beta e estáveis.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        message?.let { Text(it) }
        val available = release
        if (checking) LinearProgressIndicator(Modifier.fillMaxWidth())
        else if (available == null || !installable) {
            if (available != null) Text("Versão ${available.version} disponível. A instalação requer uma build de distribuição.")
            OutlinedButton(onClick = { attempt++ }) {
                Text("Procurar atualização", color = MaterialTheme.colorScheme.tertiary)
            }
        } else {
            Text("Versão ${available.version} disponível", style = MaterialTheme.typography.titleSmall)
            available.notes?.takeIf(String::isNotBlank)?.let { Text(it.trim(), maxLines = 8, overflow = TextOverflow.Ellipsis) }
            val percent = progress
            if (percent != null) {
                if (percent < 0) LinearProgressIndicator(Modifier.fillMaxWidth())
                else LinearProgressIndicator({ percent / 100f }, Modifier.fillMaxWidth())
                Text(if (percent < 0) "Baixando…" else "Baixando… $percent%")
            } else {
                Button(onClick = {
                    scope.launch {
                        message = null
                        try {
                            if (!context.packageManager.canRequestPackageInstalls()) {
                                message = "Permita instalar apps do maimoni nas configurações e tente de novo."
                                context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
                                return@launch
                            }
                            progress = -1
                            val apk = context.download(available) { progress = it }
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", apk)
                            context.startActivity(Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            })
                        } catch (cancel: CancellationException) {
                            throw cancel
                        } catch (failure: Exception) {
                            message = (failure as? ApiException)?.message ?: "Não foi possível instalar a atualização."
                        } finally {
                            progress = null
                        }
                    }
                }) { Text("Baixar e instalar") }
            }
        }
    }
}
