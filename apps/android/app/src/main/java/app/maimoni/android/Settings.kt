package app.maimoni.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

private enum class Panel { Currencies, Users, Sessions, Review, Exit, Clear, Discard }

@Composable
internal fun SyncStatus(store: Store, onReview: () -> Unit) {
    val conflicts = store.state.conflicts.size
    val pending = store.state.pending.size
    Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(when {
                conflicts > 0 -> "Alterações para revisar: $conflicts"
                pending > 0 -> "Alterações pendentes: $pending"
                else -> "Sem conexão com a conta"
            }, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = { if (conflicts > 0) onReview() else store.refresh() }, enabled = !store.syncing) {
                Text(if (conflicts > 0) "Revisar" else "Sincronizar", color = MaterialTheme.colorScheme.tertiary)
            }
        }
    }
}

@Composable
private fun Option(icon: ImageVector, title: String, hint: String? = null, action: () -> Unit) {
    ListItem(
        headlineContent = { Text(title) }, leadingContent = { Icon(icon, null) },
        supportingContent = hint?.let { { Text(it) } },
        modifier = Modifier.clickable(onClick = action),
    )
}

@Composable
internal fun Settings(
    store: Store,
    appearance: Appearance,
    onChange: (Appearance) -> Unit,
    onBack: () -> Unit,
    files: Files,
) {
    val account = store.session
    val uri = LocalUriHandler.current
    var panel by rememberSaveable { mutableStateOf<Panel?>(null) }
    val close = { panel = null }
    BackHandler(panel != null) { close() }
    when (panel) {
        Panel.Currencies -> return Currencies(store.budget, store::change, close)
        Panel.Users -> if (account?.admin == true) return Users(requireNotNull(store.http), account.id, close)
        Panel.Sessions -> return SessionList(requireNotNull(store.http), close)
        Panel.Review -> return Review(store, close)
        Panel.Clear -> {
            var confirmation by remember { mutableStateOf("") }
            AlertDialog(
                onDismissRequest = close,
                title = { Text("Apagar todos os dados?") },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(if (store.local) "Os meses e o template serão apagados deste aparelho. As moedas permanecem."
                            else "Os meses e o template serão apagados da conta em todos os aparelhos. Moedas e sessões permanecem.")
                        OutlinedTextField(confirmation, { confirmation = it }, singleLine = true,
                            label = { Text("Digite “apagar” para confirmar") })
                    }
                },
                confirmButton = {
                    Button(
                        enabled = confirmation.trim().equals("apagar", ignoreCase = true),
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                        onClick = { close(); store.clearData() },
                    ) { Text("Apagar tudo") }
                },
                dismissButton = { TextButton(onClick = close) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) } },
            )
        }
        Panel.Discard -> Confirm(
            "Sair e descartar?", "As alterações não enviadas ou em conflito serão perdidas.", "Descartar", close,
        ) { close(); store.signOut(false) }
        Panel.Exit -> AlertDialog(
            onDismissRequest = close,
            title = { Text("Sair da conta?") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (store.pending) {
                        Text("Ainda há alterações pendentes nesta conta.")
                        Button(onClick = {
                            if (store.state.conflicts.isNotEmpty()) panel = Panel.Review else { store.refresh(); close() }
                        }) { Text(if (store.state.conflicts.isNotEmpty()) "Revisar" else "Enviar agora") }
                        TextButton(onClick = { panel = Panel.Discard }) {
                            Text("Sair e descartar", color = MaterialTheme.colorScheme.error)
                        }
                    } else {
                        Text("Você pode manter uma cópia local. Os dados da conta serão preservados.")
                        Button(onClick = { close(); store.signOut(true) }) { Text("Sair e usar sem conta") }
                        OutlinedButton(onClick = { close(); store.signOut(false) }) {
                            Text("Só sair", color = MaterialTheme.colorScheme.onSurface)
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = close) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) } },
        )
        null -> Unit
    }
    Column {
        Heading("Ajustes", onBack = onBack)
        Column(Modifier.widthIn(max = 620.dp).verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            if (account == null) {
                if (!store.preview) {
                    Option(Icons.Rounded.Person, "Usar com uma conta", "Entre ou crie uma conta para sincronizar este orçamento.") {
                        store.moving = true
                    }
                }
                ListItem(
                    leadingContent = { Icon(Icons.Rounded.Backup, null) },
                    headlineContent = { Text("Backup do Google") },
                    supportingContent = { Text("Inclui o orçamento local no backup do aparelho.") },
                    trailingContent = { Switch(store.backup, store::changeBackup) },
                )
                Option(Icons.Rounded.FileOpen, "Importar dados", action = files.open)
            } else {
                Option(Icons.Rounded.Devices, account.name.ifBlank { account.email.ifBlank { "Minha conta" } },
                    if (account.email.isBlank()) "Sessões" else "Sessões · ${account.email}") { panel = Panel.Sessions }
                if (account.admin) Option(Icons.Rounded.ManageAccounts, "Usuários") { panel = Panel.Users }
                val syncStatus = when {
                    store.syncing -> "Sincronizando…"
                    store.stalled -> "Falha na sincronização. Toque para tentar de novo."
                    store.state.conflicts.isNotEmpty() -> "Há alterações para revisar."
                    store.pending -> "Há alterações para enviar."
                    else -> store.lastSync?.let {
                        val time = java.time.format.DateTimeFormatter.ofPattern("dd/MM 'às' HH:mm:ss")
                            .withZone(java.time.ZoneId.systemDefault()).format(it)
                        "Última sincronização em $time"
                    }
                }
                Option(Icons.Rounded.Sync, "Sincronizar agora", syncStatus) { store.resume() }
                if (store.state.conflicts.isNotEmpty()) {
                    Option(Icons.Rounded.Warning, "Revisar alterações") { panel = Panel.Review }
                }
            }
            Option(Icons.Rounded.SaveAlt, "Exportar dados", action = files.save)
            if (account != null) Option(Icons.AutoMirrored.Rounded.Logout, "Sair") { panel = Panel.Exit }
            HorizontalDivider()
            Option(Icons.Rounded.CurrencyExchange, "Moedas", store.budget.offered.joinToString()) { panel = Panel.Currencies }
            Text("Aparência", Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = MaterialTheme.typography.titleMedium)
            Row(Modifier.selectableGroup().padding(horizontal = 10.dp)) {
                Appearance.entries.forEach { option ->
                    Row(Modifier.weight(1f).heightIn(min = 48.dp)
                        .selectable(option == appearance, role = Role.RadioButton) { onChange(option) },
                        verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(option == appearance, null,
                            colors = RadioButtonDefaults.colors(selectedColor = MaterialTheme.colorScheme.tertiary))
                        Text(option.label, Modifier.padding(start = 6.dp), style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
            HorizontalDivider()
            Updates()
            Option(Icons.Rounded.PrivacyTip, "Política de privacidade") {
                runCatching { uri.openUri("$SERVER_URL/privacy") }.onFailure { store.error = "Não foi possível abrir a política." }
            }
            if (store.local || store.purge) {
                Option(Icons.Rounded.DeleteForever, "Apagar todos os dados") { panel = Panel.Clear }
            }
        }
    }
}

@Composable
internal fun Review(store: Store, onBack: () -> Unit) {
    Column {
        Heading("Revisar alterações", onBack = onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (store.state.conflicts.isEmpty()) Text("Tudo revisado.")
            store.state.conflicts.forEach { conflict ->
                Text(conflict.label, style = MaterialTheme.typography.titleLarge)
                conflict.reason?.let { Text(it) }
                Text("Neste aparelho\n${conflict.mine}")
                conflict.theirs?.let { Text("Na conta\n$it") }
                if (conflict.canKeep) Button(onClick = { store.resolve(conflict, true) }) { Text("Usar o meu") }
                OutlinedButton(onClick = { store.resolve(conflict, false) }) {
                    Text(if (conflict.canKeep) "Usar o da conta" else "Descartar alteração", color = MaterialTheme.colorScheme.onSurface)
                }
                HorizontalDivider()
            }
        }
    }
}
