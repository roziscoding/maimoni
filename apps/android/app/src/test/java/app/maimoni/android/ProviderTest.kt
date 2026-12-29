package app.maimoni.android

import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class ProviderTest {
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
    private val url = "http://127.0.0.1:${server.address.port}"
    private val http = Http(baseUrl = url)
    private val received = mutableListOf<String>()

    init {
        server.createContext("/api/auth/") { exchange ->
            exchange.use {
                val path = it.requestURI.path.substringAfter("/api/auth/")
                received.add(path)
                val headers = it.requestHeaders
                val data = it.requestBody.bufferedReader().readText()
                val valid = when (path) {
                    "passkey/generate-authenticate-options" -> {
                        it.responseHeaders.add("Set-Cookie", "challenge=test%2Bvalue; HttpOnly; Path=/")
                        it.requestMethod == "GET"
                    }
                    "passkey/verify-authentication" -> headers.getFirst("Cookie") == "challenge=test%2Bvalue" &&
                        headers.getFirst("Origin") == url && JSONObject(data).getJSONObject("response").getString("id") == "test"
                    "sign-in/social" -> JSONObject(data).let { body ->
                        body.getString("provider") == "google" && body.getJSONObject("idToken").getString("token") == "test" &&
                            headers.getFirst("Cookie") == null
                    }
                    else -> false
                }
                val ok = valid && headers.getFirst("Authorization") == null
                val reply = if (it.requestMethod == "GET") JSONObject().put("challenge", "local")
                else JSONObject().put("user", JSONObject().put("id", "owner")).put("token", "session")
                val bytes = reply.toString().toByteArray()
                it.sendResponseHeaders(if (ok) 200 else 400, bytes.size.toLong())
                it.responseBody.write(bytes)
            }
        }
        server.start()
    }

    @After
    fun stop() = server.stop(0)

    @Test
    fun sendsTheGoogleTokenWithoutSessionCookies() = runBlocking {
        assertEquals("session", http.googleSession("test").token)
    }

    @Test
    fun sendsTheAssertionWithTheOriginalChallengeCookie() = runBlocking {
        val session = http.passkeySession { options ->
            assertEquals("local", options.getString("challenge"))
            JSONObject().put("id", "test")
        }
        assertEquals("owner", session.id)
    }

    @Test
    fun cancellationSkipsVerification() = runBlocking {
        val failure = runCatching { http.passkeySession { throw CancellationException() } }.exceptionOrNull()
        assertTrue(failure is CancellationException)
        assertEquals(listOf("passkey/generate-authenticate-options"), received)
    }
}
