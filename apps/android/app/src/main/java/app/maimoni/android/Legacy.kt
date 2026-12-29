package app.maimoni.android

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

// Drift used path_provider's application support directory (filesDir on Android).
// Never create or migrate this file, and don't let the default corruption handler delete it.
private fun File.openLegacy(): SQLiteDatabase = SQLiteDatabase.openDatabase(
    absolutePath, null, SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS,
) { error("Não foi possível ler os dados da versão anterior.") }

internal fun legacyLocal(context: Context): Pair<Budget, Boolean>? {
    val file = listOf("local", "local-nobackup")
        .map { File(context.filesDir, "$it/maimoni.sqlite") }
        .firstOrNull { it.isFile } ?: return null
    return file.openLegacy().use { db -> restoreLocal(db::queryRows) }
}

internal fun restoreLocal(queryRows: (String) -> List<JSONObject>): Pair<Budget, Boolean>? {
    val setting = queryRows("SELECT value FROM meta WHERE key = 'onboarded'").singleOrNull()
    val budget = restoreBudget(emptyMap(), queryRows)
    // Flutter cleared every table on leaving local mode, but kept the SQLite file.
    if (setting == null && budget == Budget(emptyList(), emptyList())) return null
    return budget to (setting?.getString("value") == "true")
}

internal fun legacyAccount(context: Context, userId: String): SyncState? {
    val file = File(context.filesDir, "account/maimoni.sqlite")
    if (!file.isFile) return null
    return file.openLegacy().use { db ->
        val owner = db.queryRows("SELECT value FROM meta WHERE key = 'user_id'").singleOrNull()
        if (!owner?.getString("value").equals(userId, ignoreCase = true)) return null
        val versions = db.queryRows("SELECT * FROM record_versions")
            .associate { it.getString("recordId") to it.getInt("version") }
        val budget = restoreBudget(versions, db::queryRows)
        restoreEdits(
            budget, versions, db.queryRows("SELECT * FROM outbox ORDER BY seq"),
            db.queryRows("SELECT * FROM conflicts ORDER BY id"),
        )
    }
}

private val snakeCase = Regex("_([a-z])")
private val flags = setOf("main", "enabled", "paid", "needsReview", "variable")

internal fun driftRow(columns: Array<out String>, read: (Int) -> Any?): JSONObject = JSONObject().apply {
    columns.forEachIndexed { index, column ->
        val key = snakeCase.replace(column) { it.groupValues[1].uppercase() }
        val value = read(index)
        put(key, if (key in flags && value is Number) value.toInt() != 0 else value ?: JSONObject.NULL)
    }
}

private fun SQLiteDatabase.queryRows(sql: String): List<JSONObject> = rawQuery(sql, null).use { cursor ->
    val columns = cursor.columnNames
    buildList {
        while (cursor.moveToNext()) {
            add(driftRow(columns) { i ->
                when (cursor.getType(i)) {
                    Cursor.FIELD_TYPE_INTEGER -> cursor.getLong(i)
                    Cursor.FIELD_TYPE_FLOAT -> cursor.getDouble(i)
                    Cursor.FIELD_TYPE_STRING -> cursor.getString(i)
                    Cursor.FIELD_TYPE_NULL -> null
                    else -> error("Registro inválido na versão anterior.")
                }
            })
        }
    }
}

internal fun restoreBudget(versions: Map<String, Int>, queryRows: (String) -> List<JSONObject>): Budget {
    fun records(sql: String) = queryRows(sql).onEach { row ->
        row.put("version", versions[row.getString("id")] ?: 1)
    }
    val rates = JSONObject()
    val info = JSONObject()
    for (row in queryRows("SELECT base, rates, source, fetched_at FROM stored_rates")) {
        val base = row.getString("base")
        val source = row.getString("source")
        rates.put(base, JSONObject(row.getString("rates")))
        info.put(base, JSONObject().put("source", source)
            .put("fetchedAt", row.getString("fetchedAt")).put("stale", source == "cache"))
    }
    val items = records("SELECT * FROM month_items ORDER BY position, created_at").groupBy { it.getString("monthId") }
    val spends = records("SELECT * FROM daily_spends ORDER BY day, created_at").groupBy { it.getString("monthId") }
    val months = records("SELECT * FROM months ORDER BY year DESC, month DESC")
    val ids = months.map { it.getString("id") }.toSet()
    require(ids.containsAll(items.keys) && ids.containsAll(spends.keys)) { "Há registros sem mês na versão anterior." }
    for (month in months) {
        val id = month.getString("id")
        month.put("items", JSONArray(items[id].orEmpty()))
        month.put("spends", JSONArray(spends[id].orEmpty()))
        month.put("lockedRates", JSONObject(month.getString("lockedRates")))
        month.put("fromTemplate", true)
    }
    return cachedBudget(JSONObject().apply {
        put("currencies", JSONArray(queryRows("SELECT code AS currency, enabled, main FROM currencies ORDER BY main DESC, code")))
        put("template", JSONArray(records("SELECT * FROM template_items ORDER BY position, created_at")))
        put("months", JSONArray(months))
        put("liveRates", rates)
        put("rateInfo", info)
    })
}

private fun JSONObject.collection(): String {
    val type = getString("type")
    if (type == "templateItem") return "template/items"
    val month = "months/${getInt("year")}/${getInt("month")}"
    return when (type) {
        "month" -> month
        "monthItem" -> "$month/items"
        "dailySpend" -> "$month/spends"
        else -> error("Tipo de alteração desconhecido.")
    }
}

internal fun restoreEdits(
    budget: Budget,
    versions: Map<String, Int>,
    outbox: List<JSONObject>,
    conflicts: List<JSONObject>,
): SyncState {
    val edits = mutableListOf<Edit>()
    for (row in outbox) {
        val id = row.getString("recordId")
        val collection = row.collection()
        val target = if (row.getString("type") == "month") collection else "$collection/$id"
        var base = row.stringOrNull("base") ?: "{}"
        val sent = row.stringOrNull("sent")
        val version = versions[id] ?: 0
        val op = row.getString("op")
        if (op == "delete") {
            // A creation deleted after sending, but before its response, only has "sent".
            val prior = requireNotNull(row.stringOrNull("base") ?: sent)
            edits += Edit(id, target, "DELETE", version, prior, sent ?: prior)
            continue
        }
        require(op == "create" || op == "update")
        var creating = op == "create"
        val current = requireNotNull(budget.record(id))
        // Flutter keeps one outbox row per record. Replay the exact request it may have sent
        // before sending a second edit made while that request was in flight.
        for (value in listOfNotNull(sent, current.toString())) {
            val edit = if (creating) Edit(id, collection, "POST", version, base, value)
                else Edit(id, target, "PATCH", version, base, value)
            if (edit.changes().length() != 0) edits += edit
            base = value
            creating = false
        }
    }
    val recovered = conflicts.map { row ->
        val id = row.getString("recordId")
        val collection = row.collection()
        val path = if (row.getString("type") == "month") collection else "$collection/$id"
        val current = budget.record(id)
        val kind = row.getString("kind")
        val lost = JSONObject(row.getString("lost"))
        val before = current?.toString() ?: "{}"
        val after = if (lost.length() == 0 || current == null) row.getString("mine")
            else JSONObject(before).overlay(lost).toString()
        val method = if (kind == "deleted") "DELETE" else "PATCH"
        val edit = Edit(id, path, method, versions[id] ?: 0, before, after)
        if (kind == "rejected") Conflict(edit, null, row.stringOrNull("message") ?: "A conta recusou a alteração.")
        else Conflict(edit, current?.toString())
    }
    return SyncState(budget, edits, recovered)
}
