package app.maimoni.android

import java.io.IOException
import java.time.Instant
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import org.json.JSONObject
import org.json.JSONTokener

const val SERVER_URL = BuildConfig.SERVER_URL

class ApiException(message: String, val status: Int = 0, val data: JSONObject? = null) : IOException(message) {
    val code get() = data?.optString("code")
}

data class Response(val data: Any?, val token: String?, val cookies: List<String>)

private val client = OkHttpClient.Builder()
    .callTimeout(30, TimeUnit.SECONDS)
    .followRedirects(false)
    .build()

private suspend fun fetch(request: Request): Response = withContext(Dispatchers.IO) {
    try {
        client.newCall(request).execute().use { result ->
            val text = result.body?.string().orEmpty()
            val data = if (text.isBlank()) null else runCatching { JSONTokener(text).nextValue() }.getOrNull()
            if (!result.isSuccessful) {
                val obj = data as? JSONObject
                val message = (obj?.opt("error") as? String) ?: (obj?.opt("message") as? String)
                throw ApiException(message ?: "Erro do servidor (${result.code})", result.code, obj)
            }
            if (text.isNotBlank() && data == null) throw ApiException("Resposta inválida do servidor.")
            Response(data, result.header("set-auth-token"), result.headers("set-cookie"))
        }
    } catch (e: ApiException) {
        throw e
    } catch (_: IOException) {
        throw ApiException("Sem conexão com o servidor.")
    }
}

class Http(var token: String? = null, internal val baseUrl: String = SERVER_URL, private val onToken: (String) -> Unit = {}) {
    suspend fun request(
        method: String,
        path: String,
        body: Any? = null,
        headers: Map<String, String> = emptyMap(),
    ): Response {
        val bearer = token
        val payload = body?.toString()?.toRequestBody("application/json".toMediaType())
            ?: if (method in listOf("POST", "PUT", "PATCH")) byteArrayOf().toRequestBody() else null
        val request = Request.Builder().url("$baseUrl/api/${path.trimStart('/')}")
            .header("User-Agent", "maimoni-app (android)")
            .method(method, payload)
        if (bearer != null) request.header("Authorization", "Bearer $bearer")
        headers.forEach { (key, value) -> request.header(key, value) }
        val response = fetch(request.build())
        if (bearer != null && bearer == token && !response.token.isNullOrBlank() && response.token != bearer) {
            token = response.token
            onToken(response.token)
        }
        return response
    }
}

internal suspend fun rates(base: String, account: Http?): Pair<Map<String, Double>, RateInfo> {
    require(base in supportedCurrencies)
    val quotes = supportedCurrencies - base
    fun parse(data: Any?): Map<String, Double> {
        val rates = (data as JSONObject).getJSONObject("rates")
        return quotes.associateWith { code -> rates.getDouble(code).also { require(it.isFinite() && it > 0) } }
    }
    if (account != null) {
        val data = account.request("GET", "/rates/live?base=$base").data as JSONObject
        return parse(data) to RateInfo(data.getString("source"), Instant.parse(data.getString("fetchedAt")), data.getBoolean("stale"))
    }
    // Public providers must never receive a session token.
    for ((source, url) in listOf(
        "frankfurter" to "https://api.frankfurter.dev/v1/latest?base=$base&symbols=${quotes.joinToString(",")}",
        "open-er-api" to "https://open.er-api.com/v6/latest/$base",
    )) {
        try {
            return parse(fetch(Request.Builder().url(url).build()).data) to RateInfo(source, Instant.now(), false)
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            continue
        }
    }
    throw ApiException("Não foi possível atualizar as cotações.")
}
