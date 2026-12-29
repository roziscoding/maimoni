package app.maimoni.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import java.net.URLEncoder
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

private const val PAGE_SIZE = 20
private val created = DateTimeFormatter.ofPattern("dd/MM/yyyy").withZone(ZoneId.systemDefault())

internal data class Member(
    val id: String, val name: String, val email: String, val admin: Boolean,
    val banned: Boolean, val since: String,
)

internal suspend fun Http.members(page: Int, search: String): Pair<List<Member>, Int> {
    val query = if (search.isBlank()) "" else "&searchField=email&searchOperator=contains&searchValue=" +
        URLEncoder.encode(search.trim(), "UTF-8")
    val data = request("GET", "/auth/admin/list-users?limit=$PAGE_SIZE&offset=${page * PAGE_SIZE}&sortBy=createdAt&sortDirection=desc$query").data as JSONObject
    return data.rows("users").map {
        Member(it.getString("id"), it.getString("name"), it.getString("email"), "admin" in it.optString("role").split(','),
            it.optBoolean("banned"), created.format(Instant.parse(it.getString("createdAt"))))
    } to data.getInt("total")
}

internal enum class UserAction(val label: String, val route: String) {
    Create("Criar usuário", "create-user"), Reset("Enviar link de redefinição", ""),
    Promote("Tornar admin", "set-role"), Demote("Remover admin", "set-role"),
    Ban("Bloquear", "ban-user"), Unban("Desbloquear", "unban-user"), Delete("Excluir", "remove-user"),
}

internal suspend fun Http.manage(action: UserAction, user: Member?, name: String = "", email: String = "",
                                 password: String? = null, verified: Boolean = true, reason: String = ""): String {
    val body = JSONObject()
    if (action == UserAction.Create) {
        body.put("name", name.trim()).put("email", email.trim()).put("password", password)
            .put("data", JSONObject().put("emailVerified", verified))
    } else {
        body.put("userId", requireNotNull(user).id)
        when (action) {
            UserAction.Promote -> body.put("role", "admin")
            UserAction.Demote -> body.put("role", "user")
            UserAction.Ban -> if (reason.isNotBlank()) body.put("banReason", reason.trim())
            else -> Unit
        }
    }
    if (action != UserAction.Reset) request("POST", "/auth/admin/${action.route}", body)
    if (action == UserAction.Reset || action == UserAction.Create && password == null) {
        try {
            request("POST", "/password-reset", JSONObject().put("email", user?.email ?: email.trim()))
        } catch (e: ApiException) {
            if (action == UserAction.Reset) throw e
            return "Usuário criado. O link não foi enviado. Use a opção de redefinição para tentar novamente."
        }
        return "Link enviado para ${user?.email ?: email.trim()}."
    }
    return when (action) {
        UserAction.Create -> "Usuário criado."
        UserAction.Delete -> "Usuário excluído."
        else -> "Usuário atualizado."
    }
}

@Composable
internal fun Users(http: Http, self: String, onBack: () -> Unit) {
    var search by rememberSaveable { mutableStateOf("") }
    var page by rememberSaveable { mutableIntStateOf(0) }
    var revision by remember { mutableIntStateOf(0) }
    var list by remember { mutableStateOf(emptyList<Member>()) }
    var total by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var failed by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Member?>(null) }
    var action by remember { mutableStateOf<UserAction?>(null) }
    val messages = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    LaunchedEffect(page, search, revision) {
        loading = true
        failed = false
        try {
            if (search.isNotBlank()) delay(300)
            val (rows, count) = http.members(page, search)
            total = count
            list = rows
            page = page.coerceAtMost((total - 1).coerceAtLeast(0) / PAGE_SIZE)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
        } finally { loading = false }
    }
    Box(Modifier.fillMaxSize()) {
        Column(Modifier.widthIn(max = 720.dp).fillMaxSize().align(Alignment.TopCenter)) {
            Heading("Usuários", onBack = onBack) {
                IconButton(onClick = { selected = null; action = UserAction.Create }) {
                    Icon(Icons.Rounded.PersonAdd, "Criar usuário")
                }
            }
            OutlinedTextField(search, { search = it; page = 0 }, Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                singleLine = true, label = { Text("Buscar por e-mail") })
            when {
                loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
                failed -> OutlinedButton(onClick = { revision++ }, Modifier.padding(16.dp)) {
                    Text("Falha ao carregar. Tentar de novo", color = MaterialTheme.colorScheme.tertiary)
                }
                list.isEmpty() -> Text("Nenhum usuário encontrado.", Modifier.padding(16.dp))
                else -> {
                    LazyColumn(Modifier.weight(1f)) {
                        items(list, key = { it.id }) { user ->
                            var menu by remember { mutableStateOf(false) }
                            ListItem(
                                headlineContent = { Text(user.name) },
                                supportingContent = {
                                    val role = if (user.admin) "Admin" else "Usuário"
                                    val status = if (user.banned) "Bloqueado" else "Ativo"
                                    Text("${user.email}\n$role · $status · ${user.since}")
                                },
                                trailingContent = {
                                    if (user.id != self) Box {
                                        IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, "Ações de ${user.name}") }
                                        DropdownMenu(menu, { menu = false }) {
                                            listOf(UserAction.Reset,
                                                if (user.admin) UserAction.Demote else UserAction.Promote,
                                                if (user.banned) UserAction.Unban else UserAction.Ban,
                                                UserAction.Delete).forEach { option ->
                                                DropdownMenuItem(text = { Text(option.label) }, onClick = {
                                                    menu = false
                                                    selected = user
                                                    action = option
                                                })
                                            }
                                        }
                                    }
                                },
                            )
                        }
                    }
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceEvenly, Alignment.CenterVertically) {
                        OutlinedButton({ page-- }, enabled = page > 0) { Text("Anterior", color = MaterialTheme.colorScheme.onSurface) }
                        Text("${page + 1} / ${(total + PAGE_SIZE - 1) / PAGE_SIZE}")
                        OutlinedButton({ page++ }, enabled = (page + 1) * PAGE_SIZE < total) { Text("Próxima", color = MaterialTheme.colorScheme.onSurface) }
                    }
                }
            }
        }
        SnackbarHost(messages, Modifier.align(Alignment.BottomCenter))
    }
    action?.let { option ->
        UserDialog(http, option, selected, { action = null }) { result ->
            action = null
            revision++
            scope.launch { messages.showSnackbar(result) }
        }
    }
}

@Composable
private fun UserDialog(http: Http, action: UserAction, user: Member?, close: () -> Unit, done: (String) -> Unit) {
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var name by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var link by remember { mutableStateOf(true) }
    var verified by remember { mutableStateOf(true) }
    var reason by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val valid = user != null || name.isNotBlank() && android.util.Patterns.EMAIL_ADDRESS.matcher(email.trim()).matches() &&
        (link || password.length >= 8)
    AlertDialog(
        onDismissRequest = { if (!busy) close() },
        title = { Text(action.label) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (user == null) {
                    OutlinedTextField(name, { name = it }, label = { Text("Nome") }, singleLine = true)
                    OutlinedTextField(email, { email = it }, label = { Text("E-mail") }, singleLine = true)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(link, { link = it })
                        Text("Enviar link por e-mail")
                    }
                    if (!link) OutlinedTextField(password, { password = it }, label = { Text("Senha (mínimo de 8 caracteres)") },
                        singleLine = true, visualTransformation = PasswordVisualTransformation())
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(verified, { verified = it })
                        Text("Marcar e-mail como verificado")
                    }
                } else {
                    Text("${user.name} · ${user.email}")
                    Text(when (action) {
                        UserAction.Delete -> "A conta e todos os dados dessa pessoa serão apagados permanentemente."
                        UserAction.Promote -> "A pessoa poderá criar, bloquear e excluir contas e gerenciar administradores."
                        UserAction.Demote -> "A pessoa perderá o acesso à administração. Os dados serão mantidos."
                        UserAction.Ban -> "A pessoa perderá o acesso à conta."
                        UserAction.Unban -> "A pessoa poderá entrar novamente."
                        else -> "O link vale por uma hora. A senha atual continuará válida até a troca."
                    })
                    if (action == UserAction.Ban) OutlinedTextField(reason, { reason = it }, label = { Text("Motivo opcional") })
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            Button(enabled = valid && !busy, onClick = {
                busy = true
                scope.launch {
                    try {
                        done(http.manage(action, user, name, email, password.takeUnless { link }, verified, reason))
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        error = "Não foi possível concluir. Confira os dados e suas permissões."
                    } finally { busy = false }
                }
            }) { Text(action.label) }
        },
        dismissButton = { TextButton(close, enabled = !busy) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) } },
    )
}
