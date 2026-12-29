package app.maimoni.android

import java.time.Instant
import java.time.LocalDate
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class LegacyTest {
    private val month = "278fed2d-23d8-4053-a0bc-918feec9a4f1"
    private val template = "c9b5812d-2092-4e7c-a59e-bd047641a8f2"
    private val bill = "80d99d53-9e8d-465d-9d0e-50188b856b0b"
    private val spend = "ccbe5ccc-b29c-4e9c-ab34-4e05518e8359"
    private val stamp = "2026-12-10T13:31:44.543210Z"

    // Cursor values from the Drift schema, before snake_case and SQLite integer flags are decoded.
    private fun row(vararg values: Pair<String, Any?>): JSONObject =
        driftRow(values.map { it.first }.toTypedArray()) { values[it].second }

    private val tables = mapOf(
        "currencies" to listOf(
            row("currency" to "BRL", "enabled" to 1L, "main" to 1L),
            row("currency" to "EUR", "enabled" to 0L, "main" to 0L),
        ),
        "stored_rates" to listOf(
            row("base" to "BRL", "rates" to """{"EUR":0.17}""", "source" to "frankfurter", "fetched_at" to stamp),
            row("base" to "EUR", "rates" to """{"BRL":5.88}""", "source" to "cache", "fetched_at" to stamp),
        ),
        "template_items" to listOf(
            row("id" to template, "name" to "Energia", "currency" to "EUR", "kind" to "expense",
                "amount" to null, "expression" to null, "variable" to 1L, "position" to 0L, "created_at" to stamp),
        ),
        "months" to listOf(
            row("id" to month, "year" to 2026L, "month" to 12L, "main_currency" to "BRL",
                "locked_rates" to """{"EUR":0.2}""", "active_day" to 10L, "note" to null, "created_at" to stamp),
        ),
        "month_items" to listOf(
            row("id" to bill, "month_id" to month, "template_item_id" to template, "name" to "Energia",
                "currency" to "EUR", "kind" to "expense", "amount" to 30.0, "expression" to "20+10",
                "paid" to 0L, "needs_review" to 1L, "position" to 0L, "created_at" to stamp),
        ),
        "daily_spends" to listOf(
            row("id" to spend, "month_id" to month, "day" to 10L, "currency" to "EUR",
                "amount" to -3.5, "expression" to "-(3+0,5)", "note" to "Estorno", "created_at" to stamp),
        ),
    )

    private fun migrated() = restoreBudget(mapOf(bill to 5, spend to 3)) { sql ->
        tables.getValue(sql.substringAfter(" FROM ").substringBefore(" "))
    }

    @Test
    fun clearedFlutterDatabaseDoesNotBlockCopyingAnAccount() {
        assertNull(restoreLocal { emptyList() })
        val setup = restoreLocal { sql ->
            if ("FROM currencies" in sql) tables.getValue("currencies") else emptyList()
        }
        assertEquals("BRL", requireNotNull(setup).first.main)
        assertFalse(setup.second)
    }

    @Test
    fun migratesDriftRecordsAndRetainsLinksVersionsLocksAndCachedQuotes() {
        val budget = migrated()
        assertEquals(listOf("BRL"), budget.offered)
        assertNull(budget.template.single().amount)
        val plan = budget.months.single()
        val item = plan.items.single()
        assertEquals(template, item.templateId)
        assertTrue(item.variable && item.needsReview)
        assertFalse(item.paid)
        assertEquals(5, item.version)
        assertEquals(3, plan.spends.single().version)
        assertEquals(0.17, plan.rates["EUR"])
        assertEquals(0.2, plan.effectiveRates["EUR"])
        val date = LocalDate.of(2026, 12, 13)
        assertEquals(10, plan.summary(date).activeDay)
        assertEquals(-150.0, plan.summary(date).net)
        assertEquals(17.5, plan.summary(date).incomeToday, 0.0)
        assertEquals(RateInfo("frankfurter", Instant.parse(stamp), false), budget.rateInfo["BRL"])
        assertTrue(budget.rateInfo.getValue("EUR").stale)
        assertEquals(budget, cachedBudget(JSONObject(budget.cacheJson().toString())))
        val imported = importBudget(JSONObject(budget.exportJson().toString()))
        assertEquals(template, imported.months.single().items.single().templateId)
        assertEquals("-(3+0,5)", imported.months.single().spends.single().expression)
    }

    @Test
    fun refusesToSilentlyOmitAnOrphanedRow() {
        tables.getValue("daily_spends").single().put("monthId", "missing")
        assertThrows(IllegalArgumentException::class.java) { migrated() }
    }
}
