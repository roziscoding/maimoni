package app.maimoni.android

import java.net.URI
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AuthTest {
    private val user = JSONObject().put("id", "owner").put("name", "Ana").put("email", "ana@example.org")

    @Test
    fun acceptsOnlyResetAndWelcomeLinksFromTheConfiguredHost() {
        val welcome = passwordLink("$SERVER_URL/api/auth/reset-password/abc?callbackURL=%2Freset-password%3Fwelcome%3D1")
        assertTrue(requireNotNull(welcome).welcome)
        assertEquals("abc", welcome.token)
        assertEquals("xyz", passwordLink("$SERVER_URL/reset-password?token=xyz")?.token)
        assertNull(passwordLink("$SERVER_URL/reset-password?error=INVALID_TOKEN&token=xyz")?.token)
        assertNull(passwordLink("https://example.org/reset-password?token=abc"))
        assertNull(passwordLink("$SERVER_URL/other?token=abc"))
    }

    @Test
    fun keepsTheBearerHeaderAndOnboardingState() {
        val payload = JSONObject().put("user", user.put("onboarded", false)).put("token", "body")
        val signedIn = Response(payload, "header", emptyList()).session()
        assertEquals("owner", signedIn.id)
        assertEquals("header", signedIn.token)
        assertFalse(signedIn.onboarded)
    }

    @Test
    fun distinguishesTokenFallbacksFromSessionRefresh() {
        val payload = JSONObject().put("user", user).put("session", JSONObject().put("token", "nested"))
        val response = Response(payload, null, emptyList())
        assertTrue(response.session().onboarded)
        assertEquals("nested", response.session().token)
        assertEquals("stored", response.session("stored").token)
        payload.put("token", "body")
        assertEquals("body", response.session().token)
    }

    @Test
    fun rejectsIncompleteSessionsBeforeTheImport() {
        assertThrows(ApiException::class.java) { Response(JSONObject().put("user", user), null, emptyList()).session() }
        assertThrows(ApiException::class.java) { Response(JSONObject(), "token", emptyList()).session() }
        user.put("id", JSONObject.NULL)
        assertThrows(ApiException::class.java) { Response(JSONObject().put("user", user), "token", emptyList()).session() }
    }

    @Test
    fun sendsChallengeCookiesWithoutAttributes() {
        val headers = challengeHeaders(listOf("a=abc==; Path=/; HttpOnly", "b=xyz; Secure; SameSite=Lax"))
        assertEquals("a=abc==; b=xyz", headers["Cookie"])
        val url = URI(SERVER_URL)
        assertEquals("${url.scheme}://${url.authority}", headers["Origin"])
    }

    @Test
    fun passwordRulesApplyOnlyToNewAccounts() {
        val email = "ana@example.org"
        assertNull(formError(email, "short", null))
        assertNull(formError(email, null, null))
        assertEquals("Informe seu nome.", formError(email, "password", "  "))
        assertEquals("Informe a senha.", formError(email, "", null))
        assertEquals("Informe um e-mail válido.", formError("ana@", null, null))
        assertEquals("Use de 8 a 128 caracteres na senha.", formError(email, "short", "Ana"))
        assertNull(formError(" $email ", "password", "Ana"))
    }

    @Test
    fun localizesAuthFailures() {
        val error = ApiException("Failure", 401, JSONObject().put("code", "INVALID_EMAIL_OR_PASSWORD"))
        assertEquals("E-mail ou senha incorretos.", signInError(error, "fallback"))
        assertEquals("Muitas tentativas. Espere um pouco e tente de novo.", signInError(ApiException("", 429), "fallback"))
        assertEquals("fallback", signInError(ApiException("Server details", 500), "fallback"))
    }

    @Test
    fun recognizesMobileAndWebSessions() {
        assertEquals("App maimoni no Android", deviceLabel("maimoni-app (android)"))
        assertEquals("Edge no Windows", deviceLabel("Mozilla/5.0 (Windows) Chrome/1 Safari/2 Edg/3"))
        assertEquals("Dispositivo desconhecido", deviceLabel(""))
    }
}
