package app.maimoni.android

import java.time.Instant
import java.time.YearMonth
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal fun JSONObject.rows(key: String): List<JSONObject> {
    val array = getJSONArray(key)
    return List(array.length()) { array.getJSONObject(it) }
}

internal fun JSONObject.stringOrNull(key: String): String? = if (isNull(key)) null else get(key) as String

internal fun Item.fields(template: Boolean): JSONObject = JSONObject().apply {
    put("name", name)
    put("currency", currency)
    put("kind", if (income) "income" else "expense")
    put("amount", amount ?: JSONObject.NULL)
    put("expression", expression ?: JSONObject.NULL)
    if (template) put("variable", variable) else {
        put("paid", paid)
        put("needsReview", needsReview)
    }
}

internal fun Spend.fields(): JSONObject = JSONObject().apply {
    put("day", day)
    put("amount", amount)
    put("currency", currency)
    put("expression", expression ?: JSONObject.NULL)
    put("note", note.takeIf { it.isNotBlank() } ?: JSONObject.NULL)
}

internal fun Month.fields(): JSONObject = JSONObject().apply {
    put("activeDay", activeDay ?: JSONObject.NULL)
    put("note", note.takeIf { it.isNotBlank() } ?: JSONObject.NULL)
    put("lockedRates", JSONObject(lockedRates))
}

// Backups and the account cache share the same records. Only the cache carries server versions and quotes.
private fun Budget.encode(cache: Boolean): JSONObject {
    fun List<Item>.items(monthId: String?) = JSONArray(mapIndexed { index, item ->
        item.fields(monthId == null).apply {
            put("id", item.id)
            put("position", index)
            if (cache) put("version", item.version)
            if (monthId != null) {
                put("monthId", monthId)
                put("templateItemId", item.templateId ?: JSONObject.NULL)
            }
        }
    })

    return JSONObject().apply {
        put("currencies", JSONArray(currencies.map {
            JSONObject().put("currency", it.currency).put("enabled", it.enabled).put("main", it.main)
        }))
        put("template", template.items(null))
        put("months", JSONArray(months.map { month ->
            month.fields().apply {
                put("id", month.id)
                put("year", month.date.year)
                put("month", month.date.monthValue)
                put("mainCurrency", month.main)
                put("createdAt", month.createdAt)
                if (cache) {
                    put("version", month.version)
                    put("fromTemplate", month.fromTemplate)
                }
                put("items", month.items.items(month.id))
                put("spends", JSONArray(month.spends.map { spend ->
                    spend.fields().apply {
                        put("id", spend.id)
                        put("monthId", month.id)
                        put("createdAt", spend.createdAt)
                        if (cache) put("version", spend.version)
                    }
                }))
            }
        }))
        if (cache) {
            put("liveRates", JSONObject(liveRates))
            put("rateInfo", JSONObject(rateInfo.mapValues { (_, info) ->
                JSONObject().put("source", info.source).put("fetchedAt", info.fetchedAt.toString()).put("stale", info.stale)
            }))
        }
    }
}

fun Budget.cacheJson(): JSONObject = encode(cache = true)

fun Budget.exportJson(): JSONObject = encode(cache = false)
    .put("format", "maimoni-export")
    .put("version", 1)
    .put("exportedAt", Instant.now().toString())

private fun JSONObject.integer(key: String): Int {
    val number = get(key) as Number
    return number.toInt().also { require(it.toDouble() == number.toDouble()) }
}

private fun JSONObject.value(): Double? {
    val value = get("amount")
    if (value === JSONObject.NULL) return null
    return (value as Number).toDouble().also { require(it.isFinite() && kotlin.math.abs(it) <= 999_999_999_999.99) }
}

internal fun JSONObject.rates(): Map<String, Double> = keys().asSequence().associateWith { code ->
    (get(code) as Number).toDouble().also { require(it > 0 && it.isFinite()) }
}

internal fun JSONObject.readItem(template: Boolean, variable: Boolean = false): Item {
    val kind = getString("kind")
    require(kind == "expense" || kind == "income")
    return Item(
        id = getString("id"),
        name = get("name") as String,
        currency = getString("currency"),
        income = kind == "income",
        amount = value(),
        expression = stringOrNull("expression"),
        variable = if (template) get("variable") as Boolean else variable,
        paid = !template && get("paid") as Boolean,
        needsReview = !template && get("needsReview") as Boolean,
        templateId = if (template) null else stringOrNull("templateItemId"),
        version = optInt("version", 1),
    )
}

internal fun JSONObject.readSpend() = Spend(
    id = getString("id"),
    day = integer("day"),
    amount = requireNotNull(value()),
    currency = getString("currency"),
    note = stringOrNull("note").orEmpty(),
    expression = stringOrNull("expression"),
    createdAt = getString("createdAt"),
    version = optInt("version", 1),
)

private enum class Source { Export, Snapshot, Cache }

private fun JSONObject.decode(source: Source): Budget {
    val currencies = rows("currencies").map {
        UserCurrency(it.getString("currency"), it.get("enabled") as Boolean, it.get("main") as Boolean)
    }
    val codes = currencies.map { it.currency }.toSet()
    require(codes.size == currencies.size && codes.all { it in supportedCurrencies })
    if (currencies.isNotEmpty()) require(currencies.singleOrNull { it.main }?.enabled == true)
    val live = if (source == Source.Cache) getJSONObject("liveRates") else JSONObject()
    val info = optJSONObject("rateInfo")
    val quotes = live.keys().asSequence().associateWith { live.getJSONObject(it).rates() }
    val ids = mutableSetOf<UUID>()
    fun JSONObject.recordId(): String {
        val id = getString("id")
        val uuid = UUID.fromString(id)
        require(uuid.toString().equals(id, ignoreCase = true) && ids.add(uuid))
        if (source != Source.Export) integer("version")
        return id
    }
    val inUse = mutableSetOf<String>()
    fun checkCurrency(code: String) {
        require(code in codes || source == Source.Cache && code in supportedCurrencies)
        inUse.add(code)
    }
    fun JSONObject.items(monthId: String?, templates: Map<String, Item>): List<Item> {
        val key = if (monthId == null) "template" else "items"
        return rows(key).map { row ->
            row.recordId()
            if (monthId != null) require(row.getString("monthId") == monthId && row.has("templateItemId"))
            require(row.has("expression"))
            val link = row.stringOrNull("templateItemId")
            require(link == null || link in templates)
            val item = row.readItem(monthId == null, templates[link]?.variable == true)
            checkCurrency(item.currency)
            require((item.expression?.length ?: 0) <= 200)
            row.integer("position") to if (source == Source.Export) item.copy(version = 1) else item
        }.sortedBy { it.first }.map { it.second }
    }
    val template = items(null, emptyMap())
    val templates = template.associateBy { it.id }
    val dates = mutableSetOf<YearMonth>()
    val months = rows("months").map { row ->
        val id = row.recordId()
        val date = YearMonth.of(row.integer("year"), row.integer("month"))
        require(date.year in 2000..2100 && dates.add(date))
        val main = row.getString("mainCurrency")
        checkCurrency(main)
        val locked = row.getJSONObject("lockedRates").rates()
        require(locked.keys.all { it in supportedCurrencies })
        require(row.has("activeDay") && row.has("note"))
        val activeDay = if (row.isNull("activeDay")) null else row.integer("activeDay")
        require(activeDay == null || activeDay in 1..date.lengthOfMonth() + 1)
        val spends = row.rows("spends").map { entry ->
            entry.recordId()
            require(entry.getString("monthId") == id && entry.has("expression") && entry.has("note"))
            val spend = entry.readSpend()
            Instant.parse(spend.createdAt)
            checkCurrency(spend.currency)
            require(spend.day in 1..date.lengthOfMonth() && (spend.expression?.length ?: 0) <= 200)
            if (source == Source.Export) spend.copy(version = 1) else spend
        }
        val created = row.getString("createdAt")
        Instant.parse(created)
        Month(
            date = date, id = id, main = main, createdAt = created,
            activeDay = activeDay, note = row.stringOrNull("note").orEmpty(),
            rates = quotes[main].orEmpty(), lockedRates = locked,
            items = row.items(id, templates), spends = spends,
            version = if (source == Source.Export) 1 else row.integer("version"),
            fromTemplate = source != Source.Cache || row.getBoolean("fromTemplate"),
        )
    }
    return Budget(
        months.sortedByDescending { it.date }, template,
        currencies.map { it.copy(inUse = it.currency in inUse) }, quotes,
        quotes.keys.mapNotNull { base ->
            val row = info?.optJSONObject(base) ?: return@mapNotNull null
            base to RateInfo(row.getString("source"), java.time.Instant.parse(row.getString("fetchedAt")), row.getBoolean("stale"))
        }.toMap(),
    )
}

fun cachedBudget(json: JSONObject): Budget = json.decode(Source.Cache)

fun snapshotBudget(json: JSONObject, userId: String): Budget {
    require(json.getString("userId").equals(userId, ignoreCase = true)) { "A sessão mudou de conta." }
    return json.decode(Source.Snapshot)
}

fun importBudget(json: JSONObject): Budget {
    require(json.optString("format") == "maimoni-export") { "Esse arquivo não é um export do maimoni." }
    require((json.opt("version") as? Number)?.toDouble() == 1.0) { "Versão do arquivo incompatível. Atualize o aplicativo." }
    return try {
        Instant.parse(json.getString("exportedAt"))
        json.decode(Source.Export)
    } catch (cause: Exception) {
        throw IllegalArgumentException("Esse arquivo do maimoni está incompleto ou contém dados inválidos.", cause)
    }
}
