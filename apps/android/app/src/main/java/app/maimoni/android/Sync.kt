package app.maimoni.android

import java.io.Serializable
import org.json.JSONArray
import org.json.JSONObject

data class SyncRequest(
    val path: String,
    val method: String,
    val body: JSONObject? = null,
    val expectedMonthId: String? = null,
)

internal suspend fun Http.send(write: SyncRequest): Response {
    // These endpoints address the month by date. It may have been recreated while offline.
    if (write.expectedMonthId != null) {
        val path = if (write.method == "DELETE") write.path else write.path.substringBeforeLast('/')
        val detail = request("GET", path).data as JSONObject
        if (detail.getJSONObject("month").getString("id") != write.expectedMonthId) {
            val message = "O mês foi substituído na conta. Atualize os dados antes de continuar."
            throw ApiException(message, 404, JSONObject().put("error", message))
        }
    }
    return request(write.method, write.path, write.body)
}

private val Month.path get() = "months/${date.year}/${date.monthValue}"

// These writes need server-assigned IDs, ordering or account-wide validation. Drain offline edits
// first and replace the cache from /sync/snapshot after the write, as on iOS.
fun onlineRequest(before: Budget, after: Budget): SyncRequest? {
    if (before.currencies.map { it.copy(inUse = false) } != after.currencies.map { it.copy(inUse = false) }) {
        return SyncRequest("settings/currencies", "PUT", JSONObject().apply {
            put("main", after.main)
            put("currencies", JSONArray(after.currencies.map {
                JSONObject().put("currency", it.currency).put("enabled", it.enabled)
            }))
        })
    }
    val old = before.months.associateBy { it.id }
    val next = after.months.associateBy { it.id }
    old.values.firstOrNull { it.id !in next }?.let { return SyncRequest(it.path, "DELETE", expectedMonthId = it.id) }
    next.values.firstOrNull { it.id !in old }?.let { month ->
        return SyncRequest("months", "POST", JSONObject().apply {
            put("year", month.date.year)
            put("month", month.date.monthValue)
            put("mainCurrency", month.main)
            put("source", if (month.fromTemplate) "template" else "previous")
        })
    }
    fun reorder(path: String, from: List<Item>, to: List<Item>): SyncRequest? {
        if (from === to || from.size != to.size) return null
        val ids = to.map { it.id }
        val prior = from.map { it.id }
        if (ids == prior || ids.toSet() != prior.toSet()) return null
        return SyncRequest("$path/items/order", "PUT", JSONObject().put("ids", JSONArray(ids)))
    }
    for (month in after.months) {
        val prior = old.getValue(month.id)
        if (prior.items === month.items) continue
        val links = prior.items.associate { it.id to it.templateId }
        month.items.firstOrNull { it.templateId != null && it.templateId != links[it.id] }?.let {
            return SyncRequest("${month.path}/items/${it.id}/promote", "POST")
        }
        reorder(month.path, prior.items, month.items)?.let { return it }
    }
    return reorder("template", before.template, after.template)
}

private fun JSONObject.same(other: JSONObject, keys: List<String>) = keys.all { key ->
    val left = opt(key)
    val right = other.opt(key)
    when {
        left is Number && right is Number -> left.toDouble() == right.toDouble()
        left is JSONObject && right is JSONObject -> left.rates() == right.rates()
        else -> left == right || isNull(key) && other.isNull(key)
    }
}

internal fun JSONObject.overlay(values: JSONObject): JSONObject = apply {
    values.keys().forEach { key -> put(key, values.get(key)) }
}

// Store immutable snapshots, including the exact edit being sent. Later edits append to the
// queue, so losing a POST reply cannot turn a retry into a second spend with another ID.
data class Edit(
    val id: String,
    val path: String,
    val method: String,
    val version: Int,
    val before: String,
    val after: String,
) : Serializable {
    internal val month get() = path.startsWith("months/") && path.count { it == '/' } == 2
    internal val groups: List<List<String>>
        get() = when {
            month -> listOf("activeDay", "lockedRates", "note")
            "/spends" in path -> listOf("day", "currency", "note")
            path.startsWith("template/") -> listOf("name", "currency", "kind", "variable")
            else -> listOf("name", "currency", "kind", "paid", "needsReview")
        }.map { listOf(it) } + if (month) emptyList() else listOf(listOf("amount", "expression"))

    internal fun changes(): JSONObject {
        val base = JSONObject(before)
        val mine = JSONObject(after)
        return JSONObject().apply {
            for (group in groups) {
                if (method == "PATCH" && mine.same(base, group)) continue
                for (key in group) {
                    if (method == "POST" && key == "needsReview") continue
                    put(key, mine.opt(key) ?: JSONObject.NULL)
                }
            }
        }
    }

    internal fun request(): SyncRequest {
        if (method == "DELETE") return SyncRequest("$path?version=$version", method)
        val fields = changes()
        if (method == "POST" || month) fields.put("id", id)
        if (method == "PATCH") {
            fields.put("version", version)
            val record = JSONObject(after)
            if (fields.has("amount") && record.has("needsReview")) fields.put("needsReview", record.get("needsReview"))
        }
        return SyncRequest(path, method, fields)
    }

    internal fun json(): JSONObject = JSONObject().put("id", id).put("path", path)
        .put("method", method).put("version", version).put("before", JSONObject(before)).put("after", JSONObject(after))
}

private fun JSONObject.readEdit() = Edit(
    getString("id"), getString("path"), getString("method"), getInt("version"),
    getJSONObject("before").toString(), getJSONObject("after").toString(),
)

private val labels = mapOf(
    "name" to "Nome", "currency" to "Moeda", "kind" to "Tipo", "paid" to "Pago",
    "amount" to "Valor", "expression" to "Conta", "variable" to "Variável",
    "needsReview" to "A confirmar", "day" to "Dia", "activeDay" to "Dia aberto",
    "note" to "Nota", "lockedRates" to "Cotações travadas",
)

data class Conflict(val edit: Edit, val current: String?, val reason: String? = null) : Serializable {
    val id get() = edit.id
    val canKeep get() = current != null && reason == null && edit.method != "POST"
    val label: String get() {
        val parts = edit.path.split('/')
        val place = if (parts.first() == "template") "Template" else "${parts[2]}/${parts[1]}"
        val row = JSONObject(edit.after)
        val name = row.stringOrNull("name") ?: row.stringOrNull("note") ?: if (edit.month) "Mês" else "Gasto"
        return "$place · $name"
    }
    val mine get() = if (edit.method == "DELETE") "Excluir" else describe(JSONObject(edit.after))
    val theirs get() = current?.let { describe(JSONObject(it)) }

    private fun describe(row: JSONObject): String {
        val changes = edit.changes()
        return labels.keys.filter { changes.has(it) || edit.method == "DELETE" && row.has(it) }
            .filterNot { it == "expression" && row.isNull(it) }
            .joinToString("\n") { key ->
                val value = when {
                    row.isNull(key) -> "vazio"
                    key == "amount" -> money(row.getDouble(key), row.getString("currency"))
                    key == "kind" -> if (row.getString(key) == "income") "entrada" else "saída"
                    key == "lockedRates" -> row.getJSONObject(key).rates().entries.joinToString().ifEmpty { "nenhuma" }
                    row.opt(key) is Boolean -> if (row.getBoolean(key)) "sim" else "não"
                    else -> row.get(key).toString()
                }
                "${labels[key]}: $value"
            }
    }
}

private fun Budget.edits(next: Budget): List<Edit> = buildList {
    fun <T> diff(
        path: String, before: List<T>, after: List<T>, id: (T) -> String, version: (T) -> Int,
        fields: (T) -> JSONObject,
    ) {
        if (before === after) return
        val old = before.associateBy(id)
        val new = after.associateBy(id)
        for ((key, row) in old) {
            if (key !in new) {
                val snapshot = fields(row)
                if (path == "template/items") {
                    val links = months.flatMap { month -> month.items.filter { it.templateId == key }.map { it.id } }
                    snapshot.put("linkedItems", JSONArray(links))
                }
                val base = snapshot.toString()
                add(Edit(key, "$path/$key", "DELETE", version(row), base, base))
            }
        }
        for ((key, row) in new) {
            val previous = old[key]
            if (previous == row) continue
            val current = fields(row).toString()
            if (previous == null) add(Edit(key, path, "POST", 0, "{}", current))
            else {
                val edit = Edit(key, "$path/$key", "PATCH", version(previous), fields(previous).toString(), current)
                if (edit.changes().length() > 0) add(edit)
            }
        }
    }
    diff("template/items", template, next.template, Item::id, Item::version) { it.fields(true) }
    val previous = months.associateBy { it.id }
    for (month in next.months) {
        val prior = previous.getValue(month.id)
        if (prior === month) continue
        val edit = Edit(month.id, month.path, "PATCH", prior.version, prior.fields().toString(), month.fields().toString())
        if (edit.changes().length() > 0) add(edit)
        diff("${month.path}/items", prior.items, month.items, Item::id, Item::version) {
            it.fields(false).put("templateItemId", it.templateId ?: JSONObject.NULL)
        }
        diff("${month.path}/spends", prior.spends, month.spends, Spend::id, Spend::version) {
            it.fields().put("createdAt", it.createdAt)
        }
    }
}

internal fun Budget.record(id: String): JSONObject? {
    template.find { it.id == id }?.let { return it.fields(true).put("version", it.version) }
    for (month in months) {
        if (month.id == id) return month.fields().put("version", month.version)
        month.items.find { it.id == id }?.let { return it.fields(false).put("version", it.version) }
        month.spends.find { it.id == id }?.let { return it.fields().put("version", it.version) }
    }
    return null
}

private fun Budget.applyRecord(edit: Edit, row: JSONObject?): Budget {
    val id = edit.id
    row?.put("id", id)
    if (edit.path.startsWith("template/")) {
        if (row == null) return remove(id)
        val item = row.readItem(true)
        val restored = put(item)
        if (edit.method != "DELETE") return restored
        // The optimistic delete cleared local links. They still exist on the server if it
        // refused the deletion, even if a fresh snapshot cannot be fetched yet.
        val links = JSONObject(edit.before).optJSONArray("linkedItems") ?: return restored
        val linked = (0 until links.length()).map { links.getString(it) }.toSet()
        return restored.copy(months = months.map { month ->
            month.copy(items = month.items.map {
                if (it.id in linked && it.templateId == null) it.copy(templateId = id, variable = item.variable) else it
            })
        })
    }
    val month = months.find { edit.path == it.path || edit.path.startsWith("${it.path}/") } ?: return this
    if (edit.month) {
        // Keep a missing month until the next pull. Its children can still have edits to settle.
        if (row == null) return this
        return put(month.copy(
            activeDay = if (row.isNull("activeDay")) null else row.getInt("activeDay"),
            note = row.stringOrNull("note").orEmpty(),
            lockedRates = row.getJSONObject("lockedRates").rates(),
            version = row.getInt("version"),
        ))
    }
    if (row == null) return put(month.remove(id))
    if ("/spends" in edit.path) {
        if (!row.has("createdAt")) row.put("createdAt", month.spends.first { it.id == id }.createdAt)
        return put(month.put(row.readSpend()))
    }
    if (!row.has("templateItemId")) row.put("templateItemId", month.items.find { it.id == id }?.templateId)
    val link = row.stringOrNull("templateItemId")
    val templateItem = template.find { it.id == link }
    return put(month.put(row.readItem(false, templateItem?.variable == true).copy(templateId = templateItem?.id)))
}

data class SyncState(
    val budget: Budget,
    val pending: List<Edit> = emptyList(),
    val conflicts: List<Conflict> = emptyList(),
) : Serializable {
    // A record can be changed or deleted again while an older conflict is still waiting for review.
    private fun update(
        next: Budget,
        queue: List<Edit>,
        conflict: Conflict? = null,
    ): SyncState {
        val prior = conflicts.map { entry ->
            if (entry.reason != null) entry else entry.copy(current = next.record(entry.id)?.toString())
        }
        return SyncState(next, queue, if (conflict == null) prior else prior + conflict)
    }

    fun change(next: Budget): SyncState {
        require(onlineRequest(budget, next) == null) { "Essa alteração precisa de conexão." }
        return update(next, pending + budget.edits(next))
    }

    fun request(): SyncRequest? {
        val write = pending.firstOrNull()?.request() ?: return null
        if (write.method != "POST" || !write.path.startsWith("months/")) return write
        val month = budget.months.first { it.path == write.path.substringBeforeLast('/') }
        return write.copy(expectedMonthId = month.id)
    }

    fun reply(status: Int, body: JSONObject?): SyncState {
        val edit = pending.first()
        if (edit.method == "DELETE" && (status == 404 || status in 200..299)) return copy(pending = pending.drop(1))
        if (status in 200..299) {
            val record = requireNotNull(body?.optJSONObject("month") ?: body)
            require(record.getString("id") == edit.id)
            val version = record.getInt("version")
            // An idempotent POST retry may return a record already edited on another device.
            // Use what was sent as the base for any subsequent local changes.
            val sent = JSONObject(edit.after)
            if (edit.method == "POST" && edit.groups.any { !sent.same(record, it) }) {
                val retry = edit.copy(
                    path = "${edit.path}/${edit.id}", method = "PATCH",
                    version = version, before = edit.after,
                )
                return reconcile(retry, record)
            }
            val local = budget.record(edit.id)
            val updated = if (local != null) budget.applyRecord(edit, local.put("version", version)) else budget
            val tail = pending.drop(1).toMutableList()
            val index = tail.indexOfFirst { it.id == edit.id }
            if (index >= 0) tail[index] = tail[index].copy(version = version)
            return copy(budget = updated, pending = tail)
        }
        require(status == 400 || status == 404 || status == 409)
        return reconcile(edit, body?.optJSONObject("current"), status == 404)
    }

    private fun reconcile(edit: Edit, remote: JSONObject?, missing: Boolean = false): SyncState {
        val last = pending.last { it.id == edit.id }
        val rest = pending.filterNot { it.id == edit.id }
        if (remote == null || edit.method == "POST") {
            val refused = last.copy(before = edit.before, method = if (edit.method == "POST") "POST" else last.method)
            val message = if (missing) "O registro foi excluído da conta." else "A conta recusou a alteração."
            val original = if (missing || edit.method == "POST") null else JSONObject(edit.before).put("version", edit.version)
            return update(budget.applyRecord(edit, original), rest, Conflict(refused, null, message))
        }
        require(remote.getString("id") == edit.id)
        val version = remote.getInt("version")
        if (last.method == "DELETE") {
            val known = listOf(JSONObject(edit.before), JSONObject(edit.after), JSONObject(last.before), JSONObject(last.after))
            if (last.version != version && known.any { row -> last.groups.all { row.same(remote, it) } }) {
                val base = JSONObject(last.before).overlay(remote)
                return copy(pending = listOf(last.copy(version = version, before = base.toString())) + rest)
            }
            return update(budget.applyRecord(last, remote), rest, Conflict(last, remote.toString()))
        }

        // Amount and expression form a single edit. Rebase independent fields and retain only
        // conflicting fields for review. A lost reply can mean the first write already landed.
        val base = JSONObject(edit.before)
        val sent = JSONObject(edit.after)
        val mine = JSONObject(last.after)
        val merged = JSONObject(remote.toString())
        val lost = JSONObject()
        for (group in edit.groups) {
            val start = if (remote.same(sent, group)) sent else base
            if (mine.same(start, group) || mine.same(remote, group)) continue
            val target = if (remote.same(start, group)) merged else lost
            for (key in group) target.put(key, mine.get(key))
        }
        val retry = edit.copy(method = "PATCH", version = version, before = remote.toString(), after = merged.toString())
        val queue = if (retry.changes().length() == 0) rest else listOf(retry) + rest
        val updated = budget.applyRecord(edit, merged)
        if (lost.length() == 0) return update(updated, queue)
        val rejected = retry.copy(before = merged.toString(), after = JSONObject(merged.toString()).overlay(lost).toString())
        return update(updated, queue, Conflict(rejected, merged.toString()))
    }

    fun pull(remote: Budget): SyncState {
        if (pending.isNotEmpty()) return this
        val updated = remote.withLiveRates(budget.liveRates + remote.liveRates).copy(rateInfo = budget.rateInfo)
        return update(updated, pending)
    }

    fun resolve(conflict: Conflict, keepMine: Boolean): SyncState {
        if (conflict !in conflicts) return this
        val settled = copy(conflicts = conflicts - conflict)
        if (!keepMine) return settled
        if (!conflict.canKeep) return this
        val row = budget.record(conflict.id) ?: return this
        val next = if (conflict.edit.method == "DELETE") null else row.overlay(conflict.edit.changes())
        return settled.change(budget.applyRecord(conflict.edit, next))
    }

    fun json(): JSONObject = JSONObject().apply {
        put("budget", budget.cacheJson())
        put("pending", JSONArray(pending.map { it.json() }))
        put("conflicts", JSONArray(conflicts.map {
            JSONObject().put("edit", it.edit.json()).put("current", it.current).put("reason", it.reason)
        }))
    }
}

fun readSync(json: JSONObject) = SyncState(
    cachedBudget(json.getJSONObject("budget")),
    json.rows("pending").map { it.readEdit() },
    json.rows("conflicts").map {
        Conflict(it.getJSONObject("edit").readEdit(), it.stringOrNull("current"), it.stringOrNull("reason"))
    },
)
