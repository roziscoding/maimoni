package app.maimoni.android

import java.time.YearMonth
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class BudgetJsonTest {
    private val template = Item("Energia", null, variable = true, version = 5)
    private val income = Spend(2, -18.5, "Reembolso", "EUR", "-(12+6,50)", version = 4)
    private val budget = Budget(
        emptyList(), listOf(template),
        listOf(UserCurrency("BRL", main = true), UserCurrency("EUR")),
        liveRates = mapOf("BRL" to mapOf("EUR" to 0.17)),
        rateInfo = mapOf("BRL" to RateInfo("frankfurter", java.time.Instant.parse("2024-02-01T23:58:00Z"), false)),
    ).let { initial ->
        val month = initial.newMonth(YearMonth.of(2024, 2), true).put(income)
        initial.put(month.copy(activeDay = 30, lockedRates = mapOf("EUR" to 0.15), version = 6))
    }

    @Test
    fun exportPreservesLinksAndSignedSpendsButExcludesCacheOnlyFields() {
        val export = JSONObject(budget.exportJson().toString())
        assertEquals("maimoni-export", export.getString("format"))
        assertEquals(1, export.getInt("version"))
        assertFalse(export.has("liveRates"))
        assertFalse(export.has("rateInfo"))
        val row = export.rows("months").single()
        assertFalse(row.has("version"))
        assertEquals(template.id, row.rows("items").single().getString("templateItemId"))
        assertTrue(export.rows("template").single().isNull("amount"))
        val month = importBudget(export).months.single()
        assertEquals(income.copy(version = 1), month.spends.single())
        assertEquals(0.15, month.effectiveRates["EUR"])
        assertTrue(month.items.single().needsReview)
        assertEquals(30, month.activeDay)
    }

    @Test
    fun accountCacheKeepsVersionsAndPullPreservesLiveQuotes() {
        val cache = JSONObject(budget.cacheJson().toString())
        val restored = cachedBudget(cache)
        assertEquals(budget.months, restored.months)
        assertEquals(budget.template, restored.template)
        assertEquals(budget.liveRates, restored.liveRates)
        assertEquals(budget.rateInfo, restored.rateInfo)
        val info = restored.rateInfo.getValue("BRL")
        assertTrue(info.fresh(info.fetchedAt.plusSeconds(60)))
        assertFalse(info.fresh(info.fetchedAt.plusSeconds(120)))
        assertFalse(info.copy(stale = true).fresh(info.fetchedAt))
        cache.put("userId", "owner")
        assertThrows(IllegalArgumentException::class.java) { snapshotBudget(cache, "someone-else") }
        val snapshot = snapshotBudget(cache, "owner")
        assertTrue(snapshot.liveRates.isEmpty())
        assertEquals(restored.months, SyncState(restored).pull(snapshot).budget.months)
        val empty = Budget(emptyList(), emptyList())
        assertEquals(empty, cachedBudget(empty.cacheJson()))
    }

    @Test
    fun importRejectsInvalidDatesCurrenciesDuplicatesAndDanglingLinks() {
        fun invalid(change: (JSONObject) -> Unit) {
            val export = budget.exportJson()
            change(export)
            assertThrows(IllegalArgumentException::class.java) { importBudget(export) }
        }
        invalid { it.put("version", 2) }
        invalid { it.remove("version") }
        invalid { it.rows("currencies").first().put("enabled", false) }
        invalid { it.rows("template").single().remove("position") }
        invalid { it.rows("months").single().remove("activeDay") }
        invalid { it.rows("months").single().rows("items").single().remove("templateItemId") }
        invalid { it.rows("months").single().rows("spends").single().remove("expression") }
        invalid { it.rows("months").single().rows("spends").single().put("id", template.id.uppercase()) }
        invalid { it.rows("months").single().put("activeDay", 31) }
        invalid { it.rows("months").single().rows("spends").single().put("day", 30) }
        invalid { it.rows("months").single().rows("items").single().put("templateItemId", "missing") }
        invalid { it.getJSONArray("months").put(it.rows("months").single()) }
    }
}
