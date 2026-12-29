package app.maimoni.android

import android.net.Uri
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch
import java.time.LocalDate

internal class Files(val save: () -> Unit, val open: () -> Unit)

@Composable
internal fun Root(store: Store, appearance: Appearance, onAppearance: (Appearance) -> Unit) {
    var importing by rememberSaveable { mutableStateOf<Uri?>(null) }
    var leaving by rememberSaveable { mutableStateOf(false) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) {
        if (it != null) store.exportFile(it, store.transfer)
    }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            if (store.local || store.hasLocal) importing = uri else store.importFile(uri)
        }
    }
    val files = Files(
        save = { save.launch("maimoni-${LocalDate.now()}.json") },
        open = { open.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) },
    )
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    DisposableEffect(store) {
        val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                scope.launch { if (store.ready && store.stalled) store.resume() }
            }
        }
        connectivity.registerDefaultNetworkCallback(callback)
        onDispose { connectivity.unregisterNetworkCallback(callback) }
    }
    val budget = store.budget
    val bases = (budget.months.map { it.main } + budget.main).distinct()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, store.session?.id, store.local, budget.currencies, bases) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                if (budget.currencies.size > 1) bases.forEach { store.refreshRates(it, manual = false) }
                repeat(5) {
                    kotlinx.coroutines.delay(60_000)
                    store.updateDate()
                }
            }
        }
    }
    Surface(Modifier.fillMaxSize()) {
        key(store.session?.id, store.local) {
            when {
                !store.ready -> Box(contentAlignment = Alignment.Center) {
                    if (store.busy) CircularProgressIndicator() else Button(onClick = store::load) { Text("Tentar de novo") }
                }
                store.moving || (!store.local && store.session == null) ->
                    Welcome(store.moving, store::startLocal, files.open, { store.moving = false }, store::authenticate)
                !store.onboarded -> Box(Modifier.safeDrawingPadding()) {
                    Setup(budget, store.local, store.backup, store::changeBackup, store::change, store::finish) {
                        if (store.pending) leaving = true else store.signOut(false)
                    }
                }
                store.setupComplete != null -> Box(Modifier.safeDrawingPadding()) {
                    SetupComplete(store.setupComplete == true) {
                        store.quickEntry = store.setupComplete == true
                        store.setupComplete = null
                    }
                }
                else -> Maimoni(store, appearance, onAppearance, files)
            }
        }
    }
    if (leaving) {
        Confirm("Sair e descartar?", "As alterações não enviadas serão perdidas.", "Descartar", { leaving = false }) {
            leaving = false
            store.signOut(false)
        }
    }
    store.notice?.let { message ->
        LaunchedEffect(message) {
            android.widget.Toast.makeText(context, message, android.widget.Toast.LENGTH_SHORT).show()
            store.notice = null
        }
    }
    importing?.let { uri ->
        Confirm("Substituir os dados deste aparelho?", "O arquivo substituirá o orçamento local.", "Importar", { importing = null }) {
            importing = null
            store.importFile(uri)
        }
    }
    if (store.promptBackup) {
        Confirm("Ativar o backup do Google?", "Inclua o orçamento no backup do aparelho.", "Ativar",
            { store.promptBackup = false }) { store.changeBackup(true) }
    }
    store.transfer?.let { TransferDialog(store, it, files) }
    if (store.busy && store.ready) {
        Dialog({}, properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false)) {
            Surface(shape = MaterialTheme.shapes.extraLarge) { CircularProgressIndicator(Modifier.padding(24.dp)) }
        }
    }
    store.error?.let { message ->
        AlertDialog(
            onDismissRequest = { store.error = null },
            text = { Text(message) },
            confirmButton = { Button(onClick = { store.error = null }) { Text("Entendi") } },
        )
    }
}

@Composable
internal fun Confirm(title: String, message: String, action: String, dismiss: () -> Unit, confirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = dismiss, title = { Text(title) }, text = { Text(message) },
        confirmButton = { Button(onClick = confirm) { Text(action) } },
        dismissButton = { TextButton(onClick = dismiss) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) } },
    )
}

@Composable
private fun TransferDialog(store: Store, step: Transfer, files: Files) {
    val target = if (step == Transfer.Local || step == Transfer.ConfirmLocal) "da conta" else "deste aparelho"
    when (step) {
        Transfer.Recover -> Confirm(
            "Recuperar alterações?", "Há alterações pendentes de ${store.transferEmail}. Vamos abrir a conta para revisá-las. Seu orçamento local fica guardado em Usar sem conta.",
            "Recuperar", store::cancelTransfer, store::continueTransfer,
        )
        Transfer.ConfirmLocal, Transfer.ConfirmAccount -> Confirm(
            "Substituir os dados $target?", "Os dados $target serão apagados e substituídos pela outra cópia. Não dá para desfazer.",
            "Substituir", store::cancelTransfer, store::continueTransfer,
        )
        else -> {
            val choose = step == Transfer.Choose
            AlertDialog(
                onDismissRequest = store::cancelTransfer,
                title = { Text(if (choose) "A conta já tem dados" else "Guardar uma cópia $target?") },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (choose) {
                            Text(store.transferEmail)
                            Button(onClick = store::continueTransfer, modifier = Modifier.fillMaxWidth()) { Text("Combinar os dados") }
                            OutlinedButton(onClick = { store.transfer = Transfer.Local }) {
                                Text("Substituir os dados da conta pelos deste aparelho", color = MaterialTheme.colorScheme.onSurface)
                            }
                            OutlinedButton(onClick = { store.transfer = Transfer.Account }) {
                                Text("Substituir os dados deste aparelho pelos da conta", color = MaterialTheme.colorScheme.onSurface)
                            }
                        } else {
                            Text("Você pode exportar os dados antes de continuar.")
                            Button(onClick = files.save) { Text("Exportar dados") }
                            TextButton(onClick = { store.confirmReplacement(step) }) {
                                Text("Continuar sem exportar", color = MaterialTheme.colorScheme.tertiary)
                            }
                        }
                    }
                },
                confirmButton = { TextButton(onClick = store::cancelTransfer) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) } },
            )
        }
    }
}
