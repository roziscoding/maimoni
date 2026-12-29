package app.maimoni.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.json.JSONArray

internal fun deviceLabel(agent: String): String {
    val name = when {
        agent.startsWith("maimoni-app") || agent.startsWith("Dart/") -> "App maimoni"
        "Edg/" in agent -> "Edge"
        "OPR/" in agent -> "Opera"
        "Firefox/" in agent -> "Firefox"
        "Chrome/" in agent -> "Chrome"
        "Safari/" in agent -> "Safari"
        else -> null
    }
    val os = when {
        agent.contains("Android", true) -> "Android"
        Regex("iPhone|iPad|iOS", RegexOption.IGNORE_CASE).containsMatchIn(agent) -> "iPhone"
        Regex("Mac OS X|macOS", RegexOption.IGNORE_CASE).containsMatchIn(agent) -> "macOS"
        agent.contains("Windows", true) -> "Windows"
        agent.contains("Linux", true) -> "Linux"
        else -> null
    }
    return listOfNotNull(name, os).joinToString(" no ").ifEmpty { "Dispositivo desconhecido" }
}

private data class Device(val id: UUID, val current: Boolean, val title: String, val details: String)

private suspend fun Http.sessions(): List<Device> {
    val data = request("GET", "/sessions").data as JSONArray
    val format = DateTimeFormatter.ofPattern("dd/MM/yyyy 'às' HH:mm", portuguese).withZone(ZoneId.systemDefault())
    return List(data.length()) { index ->
        val row = data.getJSONObject(index)
        val created = format.format(Instant.parse(row.getString("createdAt")))
        val ip = row.stringOrNull("ipAddress")?.takeIf { it.isNotBlank() }
        Device(
            UUID.fromString(row.getString("id")),
            row.getBoolean("current"),
            deviceLabel(row.stringOrNull("userAgent").orEmpty()),
            listOfNotNull("Entrou em $created", ip).joinToString(" · "),
        )
    }
}

@Composable
internal fun SessionList(http: Http, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    var devices by remember(http) { mutableStateOf(emptyList<Device>()) }
    var loading by remember(http) { mutableStateOf(true) }
    var error by remember(http) { mutableStateOf<String?>(null) }

    suspend fun refresh(revoke: String? = null) {
        loading = true
        error = null
        try {
            if (revoke != null) {
                try {
                    http.request("DELETE", revoke)
                } catch (failed: ApiException) {
                    if (failed.status != 404) error = "Não foi possível encerrar a sessão."
                }
            }
            devices = http.sessions()
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            error = "Não foi possível atualizar a lista de sessões."
        } finally {
            loading = false
        }
    }

    LaunchedEffect(http) { refresh() }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Heading("Sessões", onBack = onBack)
        LazyColumn(
            Modifier.widthIn(max = 600.dp).fillMaxWidth(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (loading) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            if (error != null) item {
                Text(error.orEmpty(), color = MaterialTheme.colorScheme.error)
                OutlinedButton(onClick = { scope.launch { refresh() } }, enabled = !loading) {
                    Text("Tentar novamente", color = MaterialTheme.colorScheme.tertiary)
                }
            }
            items(devices, key = { it.id.toString() }) { device ->
                Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
                    Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            if (device.current) Text(
                                "Esta sessão", style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.tertiary,
                            )
                            Text(device.title, style = MaterialTheme.typography.titleMedium)
                            Text(device.details, style = MaterialTheme.typography.bodySmall)
                        }
                        if (!device.current) TextButton(
                            onClick = { scope.launch { refresh("/sessions/${device.id}") } },
                            enabled = !loading,
                        ) { Text("Encerrar", color = MaterialTheme.colorScheme.tertiary) }
                    }
                }
            }
            if (devices.any { !it.current }) item {
                TextButton(
                    onClick = { scope.launch { refresh("/sessions") } },
                    enabled = !loading, modifier = Modifier.fillMaxWidth(),
                ) { Text("Encerrar todas as outras", color = MaterialTheme.colorScheme.error) }
            }
        }
    }
}
