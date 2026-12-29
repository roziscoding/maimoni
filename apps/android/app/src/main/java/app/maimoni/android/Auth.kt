package app.maimoni.android

import android.app.Activity
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import java.net.URI
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject

private const val GOOGLE_WEB_CLIENT = "363526868858-6p105hdrhal86tag6thgd3ii8kgo6scj.apps.googleusercontent.com"

data class Session(
    val id: String,
    val token: String,
    val name: String,
    val email: String,
    val onboarded: Boolean,
    val admin: Boolean = false,
)

// The session is provisional until the owner has chosen how to import local data.
internal fun Response.session(previousToken: String? = null): Session {
    val payload = data as? JSONObject
    val user = payload?.optJSONObject("user")
    val id = user?.opt("id") as? String
    val bearer = sequenceOf(
        token, previousToken, payload?.opt("token"), payload?.optJSONObject("session")?.opt("token"),
    ).filterIsInstance<String>().firstOrNull { it.isNotBlank() }
    if (user == null || id.isNullOrBlank() || bearer == null) {
        throw ApiException("Resposta de autenticação inválida.")
    }
    return Session(
        id, bearer, user.optString("name"), user.optString("email"), user.optBoolean("onboarded", true),
        "admin" in user.optString("role").split(','),
    )
}

suspend fun Http.checkSession(): Session? {
    val response = request("GET", "/auth/get-session")
    if (response.data == null || response.data === JSONObject.NULL) return null
    return response.session(token)
}

suspend fun Http.finishOnboarding() {
    request("POST", "/auth/update-user", JSONObject().put("onboarded", true))
}

suspend fun Http.signOut() {
    try {
        request("DELETE", "/sessions/current")
    } catch (error: ApiException) {
        if (error.status != 401) throw error
    }
}

internal suspend fun googleEnabled(): Boolean {
    val providers = Http().request("GET", "/sign-in-providers").data as? JSONArray ?: return false
    return (0 until providers.length()).any { providers.optString(it) == "google" }
}

internal suspend fun signInEmail(email: String, password: String, name: String?, http: Http = Http()): Session {
    val body = JSONObject().put("email", email).put("password", password)
    if (name != null) body.put("name", name)
    val path = if (name == null) "/auth/sign-in/email" else "/auth/sign-up/email"
    return http.request("POST", path, body).session()
}

internal class PasswordLink(val token: String?, val welcome: Boolean)

internal fun passwordLink(value: String, server: String = SERVER_URL): PasswordLink? {
    val link = value.toHttpUrlOrNull() ?: return null
    val base = server.toHttpUrlOrNull() ?: return null
    if (link.scheme != base.scheme || link.host != base.host || link.port != base.port) return null
    val token = when {
        link.encodedPath == "/reset-password" -> link.queryParameter("token")
        link.pathSegments.size == 4 && link.pathSegments.take(3) == listOf("api", "auth", "reset-password") ->
            link.pathSegments.last()
        else -> return null
    }
    val welcome = link.queryParameter("welcome") == "1" || link.queryParameter("callbackURL") == "/reset-password?welcome=1"
    return PasswordLink(token?.takeIf { it.isNotBlank() && link.queryParameter("error") == null }, welcome)
}

internal suspend fun Http.resetPassword(token: String, password: String) {
    request("POST", "/auth/reset-password", JSONObject().put("token", token).put("newPassword", password))
}

internal suspend fun requestPasswordReset(email: String, http: Http = Http()) {
    http.request("POST", "/password-reset", JSONObject().put("email", email))
}

internal suspend fun signInGoogle(activity: Activity): Session {
    val option = GetSignInWithGoogleOption.Builder(GOOGLE_WEB_CLIENT).build()
    val request = GetCredentialRequest(listOf(option))
    val credential = CredentialManager.create(activity).getCredential(activity, request).credential
    require(credential is CustomCredential && credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL)
    val google = GoogleIdTokenCredential.createFrom(credential.data)
    return Http().googleSession(google.idToken)
}

internal suspend fun Http.googleSession(idToken: String): Session {
    val body = JSONObject()
        .put("provider", "google")
        .put("idToken", JSONObject().put("token", idToken))
    return request("POST", "/auth/sign-in/social", body).session()
}

internal fun challengeHeaders(cookies: List<String>, server: String = SERVER_URL): Map<String, String> {
    val origin = URI(server)
    return mapOf(
        "Origin" to "${origin.scheme}://${origin.rawAuthority}",
        "Cookie" to cookies.joinToString("; ") { it.substringBefore(';').trim() },
    )
}

internal suspend fun signInPasskey(activity: Activity): Session = Http().passkeySession { options ->
    val request = GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options.toString())))
    val credential = CredentialManager.create(activity).getCredential(activity, request).credential as PublicKeyCredential
    JSONObject(credential.authenticationResponseJson)
}

internal suspend fun Http.passkeySession(assertion: suspend (JSONObject) -> JSONObject): Session {
    val challenge = request("GET", "/auth/passkey/generate-authenticate-options")
    val body = JSONObject().put("response", assertion(challenge.data as JSONObject))
    return request(
        "POST", "/auth/passkey/verify-authentication", body, challengeHeaders(challenge.cookies, baseUrl),
    ).session()
}

internal fun signInError(error: Exception, fallback: String): String {
    if (error is NoCredentialException) return "Nenhuma credencial encontrada neste aparelho."
    if (error is GetCredentialUnsupportedException) return "Este aparelho não suporta esse método de entrada."
    if (error !is ApiException) return fallback
    if (error.status == 429) return "Muitas tentativas. Espere um pouco e tente de novo."
    if (error.status == 0) return error.message ?: fallback
    return when (error.code) {
        "INVALID_EMAIL_OR_PASSWORD" -> "E-mail ou senha incorretos."
        "USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL" -> "Já existe uma conta com esse e-mail. Entre com sua senha."
        "EMAIL_PASSWORD_SIGN_UP_DISABLED" -> "O cadastro está desativado neste servidor."
        "INVALID_EMAIL" -> "E-mail inválido."
        "OAUTH_LINK_ERROR" -> if (error.message == "signup disabled")
            "Não existe uma conta do maimoni para o e-mail dessa conta." else fallback
        "PASSKEY_NOT_FOUND" -> "Essa passkey não pertence a uma conta do maimoni."
        else -> fallback
    }
}
