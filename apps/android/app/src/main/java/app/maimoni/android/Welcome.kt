package app.maimoni.android

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.credentials.exceptions.GetCredentialCancellationException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private enum class Step(val title: String) {
    Welcome("maimoni"), Login("Entrar"), Register("Criar conta"),
    Reset("Redefinir senha"), Sent("Confira seu e-mail"),
}

private val emailPattern = Regex("""[^\s@]+@[^\s@]+\.[^\s@]+""")

internal fun formError(email: String, password: String?, name: String?): String? = when {
    name != null && name.isBlank() -> "Informe seu nome."
    !emailPattern.matches(email.trim()) -> "Informe um e-mail válido."
    name != null && password.orEmpty().length !in 8..128 -> "Use de 8 a 128 caracteres na senha."
    password != null && password.isEmpty() -> "Informe a senha."
    else -> null
}

@Composable
fun Welcome(
    moving: Boolean,
    onLocal: () -> Unit,
    onImport: () -> Unit,
    onBack: () -> Unit,
    onSession: (Session) -> Unit,
) {
    var step by rememberSaveable(moving) { mutableStateOf(if (moving) Step.Register else Step.Welcome) }
    var name by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var visible by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var google by remember { mutableStateOf(false) }
    val credentials = step == Step.Login || step == Step.Register
    val registering = step == Step.Register
    val focus = LocalFocusManager.current
    val activity = LocalActivity.current
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    val textColors = ButtonDefaults.textButtonColors(contentColor = colors.tertiary)
    val outline = ButtonDefaults.outlinedButtonColors(contentColor = colors.onSurface)
    val button = Modifier.fillMaxWidth().heightIn(min = 52.dp)

    LaunchedEffect(credentials) {
        if (credentials) {
            google = try {
                googleEnabled()
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (_: Exception) {
                false
            }
        }
    }

    fun go(to: Step) {
        focus.clearFocus()
        step = to
        error = null
        visible = false
        password = ""
    }

    fun back() {
        if (busy) return
        if (step == Step.Reset || step == Step.Sent) go(Step.Login)
        else if (moving) onBack() else go(Step.Welcome)
    }

    fun request(fallback: String, action: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        focus.clearFocus()
        scope.launch {
            try {
                action()
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (_: GetCredentialCancellationException) {
                // Dismissing the system picker leaves the form unchanged.
            } catch (failure: Exception) {
                error = if (step == Step.Reset && failure is ApiException && failure.status == 400)
                    "Informe um e-mail válido." else signInError(failure, fallback)
            } finally {
                busy = false
            }
        }
    }

    fun submit() {
        val fullName = name.trim().takeIf { registering }
        val address = email.trim()
        error = formError(address, password.takeIf { credentials }, fullName)
        if (error != null) return
        if (step == Step.Reset) {
            request("Não foi possível enviar o link.") {
                requestPasswordReset(address)
                go(Step.Sent)
            }
        } else {
            request(if (registering) "Não foi possível criar a conta." else "Não foi possível entrar.") {
                val session = signInEmail(address, password, fullName)
                password = ""
                onSession(session)
            }
        }
    }

    BackHandler(step != Step.Welcome) { back() }
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().imePadding(),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (step != Step.Welcome) {
            IconButton(onClick = ::back, enabled = !busy, modifier = Modifier.align(Alignment.Start).padding(8.dp)) {
                Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar")
            }
        }
        Column(
            Modifier.widthIn(max = 500.dp).fillMaxHeight().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        ) form@{
            Image(painterResource(R.drawable.maimoni), null, Modifier.size(56.dp))
            Text(step.title, style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
            if (step == Step.Welcome) {
                Text("Organize as contas do mês e veja quanto você pode gastar por dia.", color = colors.onSurfaceVariant)
                Spacer(Modifier.height(12.dp))
                Button(onLocal, button) { Text("Usar sem conta") }
                Text("Seus dados ficam só neste aparelho.", color = colors.onSurfaceVariant)
                TextButton(onImport, colors = textColors) {
                    Icon(Icons.Rounded.FileOpen, null)
                    Spacer(Modifier.width(8.dp))
                    Text("Tenho um arquivo exportado")
                }
                HorizontalDivider()
                Text("Com uma conta, você pode sincronizar seus dados e acessar o maimoni pelo navegador.", color = colors.onSurfaceVariant)
                OutlinedButton({ go(Step.Login) }, button, colors = outline) { Text("Entrar") }
                TextButton({ go(Step.Register) }, button, colors = textColors) { Text("Criar conta") }
                return@form
            }
            if (step == Step.Sent) {
                Text("Se existir uma conta para ${email.trim()}, enviamos um link para redefinir a senha. Ele vale por 1 hora.")
                Button(::back, button) { Text("Voltar para o login") }
                return@form
            }
            if (step == Step.Reset) {
                Text("Informe seu e-mail para receber um link de redefinição.", color = colors.onSurfaceVariant)
            } else if (moving) {
                Text("Vamos levar os dados deste aparelho para a conta. Se ela já tiver dados, você escolhe o que manter.")
            }
            val fields = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = colors.tertiary, focusedLabelColor = colors.tertiary, cursorColor = colors.tertiary,
            )
            if (registering) {
                OutlinedTextField(
                    name, { name = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.PersonFullName },
                    enabled = !busy, singleLine = true, label = { Text("Nome") },
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Next),
                    shape = RoundedCornerShape(16.dp), colors = fields,
                )
            }
            OutlinedTextField(
                email, { email = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.EmailAddress },
                enabled = !busy, singleLine = true, label = { Text("E-mail") },
                keyboardOptions = KeyboardOptions(
                    keyboardType = KeyboardType.Email, autoCorrectEnabled = false,
                    imeAction = if (credentials) ImeAction.Next else ImeAction.Done,
                ),
                keyboardActions = KeyboardActions(onDone = { submit() }),
                shape = RoundedCornerShape(16.dp), colors = fields,
            )
            if (credentials) {
                OutlinedTextField(
                    password, { password = it },
                    Modifier.fillMaxWidth().semantics {
                        contentType = if (registering) ContentType.NewPassword else ContentType.Password
                    },
                    enabled = !busy, singleLine = true, label = { Text("Senha") },
                    visualTransformation = if (visible) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = {
                        IconButton(onClick = { visible = !visible }, enabled = !busy) {
                            if (visible) Icon(Icons.Rounded.VisibilityOff, "Esconder a senha")
                            else Icon(Icons.Rounded.Visibility, "Mostrar a senha")
                        }
                    },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                    shape = RoundedCornerShape(16.dp), colors = fields,
                )
                if (!registering) {
                    TextButton({ go(Step.Reset) }, Modifier.align(Alignment.End), enabled = !busy, colors = textColors) {
                        Text("Esqueceu a senha?")
                    }
                }
            }
            error?.let { Text(it, color = colors.error) }
            Button(::submit, button, enabled = !busy) {
                if (busy) CircularProgressIndicator(Modifier.size(22.dp), color = colors.onSurface, strokeWidth = 2.dp)
                else Text(if (credentials) step.title else "Enviar link")
            }
            if (!credentials) return@form
            TextButton({ go(if (registering) Step.Login else Step.Register) }, button, enabled = !busy, colors = textColors) {
                Text(if (registering) "Já tenho uma conta" else "Criar conta")
            }
            if (activity != null && (google || !registering)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    HorizontalDivider(Modifier.weight(1f))
                    Text("ou", color = colors.onSurfaceVariant)
                    HorizontalDivider(Modifier.weight(1f))
                }
                if (google) {
                    OutlinedButton(
                        onClick = { request("Não foi possível entrar com o Google.") { onSession(signInGoogle(activity)) } },
                        modifier = button, enabled = !busy, colors = outline,
                    ) {
                        Image(painterResource(R.drawable.google_g), null, Modifier.size(20.dp))
                        Spacer(Modifier.width(12.dp))
                        Text("Continuar com o Google")
                    }
                }
                if (!registering) {
                    OutlinedButton(
                        onClick = { request("Não foi possível entrar com a passkey.") { onSession(signInPasskey(activity)) } },
                        modifier = button, enabled = !busy, colors = outline,
                    ) {
                        Icon(Icons.Rounded.Key, null)
                        Spacer(Modifier.width(12.dp))
                        Text("Entrar com passkey")
                    }
                }
            }
        }
    }
}

@Composable
internal fun NewPassword(link: PasswordLink, onReset: () -> Unit, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var password by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var expired by remember { mutableStateOf(link.token == null) }
    var busy by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) close() },
        title = { Text(when {
            result != null -> "Tudo pronto"
            expired -> "Link inválido ou expirado"
            link.welcome -> "Boas-vindas ao maimoni"
            else -> "Nova senha"
        }) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                when {
                    result != null -> Text(result.orEmpty())
                    expired -> {
                        Text("Peça outro link para escolher sua senha. Ele vale por uma hora.")
                        OutlinedTextField(email, { email = it }, singleLine = true, enabled = !busy,
                            label = { Text("E-mail") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
                    }
                    else -> {
                        Text("Escolha a senha que você vai usar para entrar.")
                        OutlinedTextField(password, { password = it }, Modifier.semantics { contentType = ContentType.NewPassword },
                            singleLine = true, enabled = !busy, visualTransformation = PasswordVisualTransformation(),
                            label = { Text("Senha") }, supportingText = { Text("De 8 a 128 caracteres") },
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            Button(enabled = !busy && (result != null || if (expired) emailPattern.matches(email.trim()) else password.length in 8..128),
                onClick = {
                    if (result != null) close() else {
                        busy = true
                        error = null
                        scope.launch {
                            try {
                                if (expired) {
                                    requestPasswordReset(email.trim())
                                    result = "Se existir uma conta para ${email.trim()}, enviamos um novo link."
                                } else {
                                    Http().resetPassword(requireNotNull(link.token), password)
                                    onReset()
                                    password = ""
                                    result = if (link.welcome) "Senha criada. Entre com seu e-mail e senha." else "Senha alterada. Entre com a nova senha."
                                }
                            } catch (e: ApiException) {
                                if (!expired && e.code == "INVALID_TOKEN") {
                                    password = ""
                                    expired = true
                                } else error = "Não foi possível concluir. Tente novamente."
                            } finally { busy = false }
                        }
                    }
                }) {
                Text(when {
                    result != null -> "Concluir"
                    expired -> "Enviar link"
                    link.welcome -> "Criar senha"
                    else -> "Salvar senha"
                })
            }
        },
        dismissButton = {
            if (result == null) TextButton(onClick = close, enabled = !busy) {
                Text("Cancelar", color = MaterialTheme.colorScheme.tertiary)
            }
        },
    )
}
