package app.maimoni.android

import java.time.YearMonth
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncTest {
    private val spend = Spend(9, 30.0, "Almoço", expression = "25+5", version = 3)
    private val month = Month(YearMonth.of(2026, 6), emptyList(), listOf(spend), version = 5)
    private val budget = Budget(listOf(month), emptyList(), listOf(UserCurrency("BRL", main = true)))
    private val state = SyncState(budget)

    private fun remote(entry: Spend): JSONObject = entry.fields().put("id", entry.id)
        .put("monthId", month.id).put("createdAt", entry.createdAt).put("version", entry.version)

    private fun restore(sync: SyncState) = readSync(JSONObject(sync.json().toString()))

    @Test
    fun replayMaintainsTheFirstPayloadAndAppliesTheAcknowledgedVersionToLaterEdits() {
        val new = Spend(9, 4.0, "Café")
        val first = state.change(budget.put(month.put(new)))
        val second = restore(first.change(budget.put(month.put(new.copy(amount = 6.0)))))
        assertEquals("POST", second.request()?.method)
        assertEquals(new.id, second.request()?.body?.getString("id"))
        assertEquals(4.0, second.request()?.body?.getDouble("amount"))
        assertEquals(second, second.pull(budget))
        val accepted = second.reply(201, remote(new.copy(version = 2)))
        val request = requireNotNull(accepted.request())
        assertEquals("PATCH", request.method)
        assertEquals("months/2026/6/spends/${new.id}", request.path)
        assertEquals(2, request.body?.getInt("version"))
        assertEquals(6.0, request.body?.getDouble("amount"))
        assertEquals(6.0, accepted.budget.months.single().spends.last().amount, 0.0)
    }

    @Test
    fun replayingACreateWithAChangedServerRowMergesOnlyLaterLocalChanges() {
        val created = Spend(9, 4.0, "Café")
        val first = state.change(budget.put(month.put(created)))
        val edited = first.change(budget.put(month.put(created.copy(note = "Padaria"))))
        val changed = created.copy(amount = 5.0, version = 2)
        val result = edited.reply(200, remote(changed))
        assertEquals(changed.copy(note = "Padaria"), result.budget.months.single().spends.last())
        val patch = requireNotNull(result.request())
        assertEquals("months/2026/6/spends/${created.id}", patch.path)
        assertEquals("Padaria", patch.body?.getString("note"))
        assertFalse(requireNotNull(patch.body).has("amount"))
    }

    @Test
    fun lostPatchReplyCanBeRetriedWithoutOverwritingANewerEdit() {
        val changed = spend.copy(note = "Restaurante")
        val sent = state.change(budget.put(month.put(changed)))
        val latest = sent.change(budget.put(month.put(changed.copy(note = "Jantar"))))
        val response = JSONObject().put("current", remote(changed.copy(version = 4)))
        val rebased = latest.reply(409, response)
        assertTrue(rebased.conflicts.isEmpty())
        assertEquals("Jantar", rebased.request()?.body?.getString("note"))
        assertEquals(4, rebased.request()?.body?.getInt("version"))
        assertNull(sent.reply(409, response).request())
    }

    @Test
    fun independentFieldsRetryWhileAmountAndExpressionStayTogetherForReview() {
        val local = spend.copy(amount = 40.0, expression = null, note = "Jantar")
        val other = spend.copy(amount = 45.0, expression = "40+5", version = 4)
        val sync = state.change(budget.put(month.put(local)))
        val merged = restore(sync.reply(409, JSONObject().put("current", remote(other))))
        val record = merged.budget.months.single().spends.single()
        assertEquals(other.copy(note = "Jantar"), record)
        assertEquals("Jantar", merged.request()?.body?.getString("note"))
        assertFalse(requireNotNull(merged.request()?.body).has("amount"))
        val settled = merged.reply(200, remote(record.copy(version = 5)))
        val conflict = settled.conflicts.single()
        assertTrue(conflict.canKeep)
        val keep = settled.resolve(conflict, true)
        assertEquals(40.0, keep.request()?.body?.getDouble("amount"))
        assertTrue(requireNotNull(keep.request()?.body).isNull("expression"))
        assertEquals(5, keep.request()?.body?.getInt("version"))
        assertNull(settled.resolve(conflict, false).request())
    }

    @Test
    fun rejectedTemplateDeletionRestoresItsLinksBeforeTheNextPull() {
        val entry = Item("Luz", 85.0, variable = true)
        val plan = budget.put(entry)
        val next = plan.newMonth(month.date.plusMonths(1), true)
        val original = plan.put(next)
        val deleted = restore(SyncState(original).change(original.remove(entry.id)))
        assertNull(deleted.budget.months.first().items.single().templateId)
        val remote = entry.copy(amount = 100.0).fields(true).put("id", entry.id).put("version", 2)
        val refused = deleted.reply(409, JSONObject().put("current", remote))
        val restored = restore(refused)
        assertEquals(entry.id, restored.budget.months.first().items.single().templateId)
        assertEquals(85.0, restored.budget.months.first().items.single().amount)
        assertEquals(100.0, restored.budget.template.single().amount)
    }

    @Test
    fun refusedDeleteRestoresTheRemoteRowAndOffersAVersionedRetry() {
        val deleted = state.change(budget.put(month.remove(spend.id)))
        assertEquals("months/2026/6/spends/${spend.id}?version=3", deleted.request()?.path)
        val changed = spend.copy(note = "Jantar", version = 4)
        val refused = deleted.reply(409, JSONObject().put("current", remote(changed)))
        assertEquals(changed, refused.budget.months.single().spends.single())
        val retry = refused.resolve(refused.conflicts.single(), true)
        assertEquals("months/2026/6/spends/${spend.id}?version=4", retry.request()?.path)
        assertNull(retry.reply(404, null).request())
    }

    @Test
    fun deletedOnServerRetainsTheUsersRejectedChangesForReview() {
        val sync = state.change(budget.put(month.put(spend.copy(note = "Jantar"))))
        val rejected = restore(sync.reply(404, null))
        assertNull(rejected.request())
        assertFalse(rejected.conflicts.single().canKeep)
        assertTrue(rejected.conflicts.single().mine.contains("Jantar"))
        assertTrue(rejected.budget.months.single().spends.isEmpty())
    }

    @Test
    fun monthOnlyPatchesSupplyIdentityAndRecognizeTheDetailEnvelope() {
        val updated = month.copy(activeDay = 10)
        val sync = state.change(budget.put(updated))
        assertEquals(month.id, sync.request()?.body?.getString("id"))
        assertEquals(10, sync.request()?.body?.getInt("activeDay"))
        val body = JSONObject().put("month", JSONObject().put("id", month.id).put("version", 6))
        assertEquals(6, sync.reply(200, body).budget.months.single().version)
    }

    @Test
    fun structuralOperationsRequireAnOnlineSnapshot() {
        val created = budget.newMonth(month.date.plusMonths(1), fromTemplate = false)
        val request = onlineRequest(budget, budget.put(created))
        assertEquals("previous", request?.body?.getString("source"))
        assertEquals("months", request?.path)
        assertThrows(IllegalArgumentException::class.java) { state.change(budget.put(created)) }
        val custom = Item("Academia", 100.0)
        val before = budget.put(month.put(custom))
        val after = before.promote(before.months.first(), custom)
        assertEquals("months/2026/6/items/${custom.id}/promote", onlineRequest(before, after)?.path)
    }

    @Test
    fun repeatedConflictsRetainBothEditsAndDeletingLocallyDisablesStaleActions() {
        val first = state.change(budget.put(month.put(spend.copy(note = "Café"))))
            .reply(409, JSONObject().put("current", remote(spend.copy(note = "Padaria", version = 4))))
        val current = first.budget.months.single().spends.single()
        val second = first.change(first.budget.put(month.put(current.copy(amount = 60.0))))
            .reply(409, JSONObject().put("current", remote(current.copy(amount = 80.0, version = 5))))
        val stored = restore(second)
        assertEquals(2, stored.conflicts.size)
        assertEquals("Café", stored.conflicts.first().edit.changes().getString("note"))
        assertEquals(60.0, stored.conflicts.last().edit.changes().getDouble("amount"), 0.0)
        val localDelete = stored.change(stored.budget.put(month.remove(spend.id)))
        assertTrue(localDelete.conflicts.none { it.canKeep })
        assertEquals(localDelete, localDelete.resolve(stored.conflicts.first(), keepMine = true))
        val dismissed = localDelete.resolve(localDelete.conflicts.first(), keepMine = false)
        assertEquals(1, dismissed.conflicts.size)
    }

    @Test
    fun deletingAfterAnUnansweredEditRetriesOnlyAgainstARecordTheDeviceSaw() {
        val sent = state.change(budget.put(month.put(spend.copy(note = "Padaria"))))
        val deleted = sent.change(budget.put(month.remove(spend.id)))
        val unchanged = remote(spend.copy(version = 4))
        val retry = deleted.reply(409, JSONObject().put("current", unchanged))
        assertTrue(retry.conflicts.isEmpty())
        assertEquals("months/2026/6/spends/${spend.id}?version=4", retry.request()?.path)
        val changed = remote(spend.copy(note = "Mercado", version = 5))
        val conflict = retry.reply(409, JSONObject().put("current", changed))
        assertTrue(conflict.conflicts.single().canKeep)
        assertNull(conflict.request())
    }

    @Test
    fun restoreFlutterDeleteWithUnconfirmedCreationCanRecoverTheSentRecord() {
        val row = JSONObject().put("recordId", spend.id).put("type", "dailySpend").put("op", "delete")
            .put("year", 2026).put("month", 6).put("sent", remote(spend).toString())
        val deleted = budget.put(month.remove(spend.id))
        val recovered = restoreEdits(deleted, emptyMap(), listOf(row), emptyList())
        val rejected = recovered.reply(400, null)
        assertEquals(spend.note, rejected.budget.months.single().spends.single().note)
        assertFalse(rejected.conflicts.single().canKeep)
    }

    @Test
    fun legacyOutboxRecoversTheSentAndLatestValuesIndependently() {
        val sent = spend.copy(note = "Mercado")
        val latest = sent.copy(amount = 50.0, expression = null)
        val entry = JSONObject().put("recordId", spend.id).put("type", "dailySpend").put("op", "update")
            .put("year", 2026).put("month", 6).put("base", remote(spend).toString()).put("sent", remote(sent).toString())
        val recovered = restoreEdits(budget.put(month.put(latest)), mapOf(spend.id to 3), listOf(entry), emptyList())
        assertEquals("Mercado", recovered.request()?.body?.getString("note"))
        assertEquals(2, recovered.pending.size)
        val remaining = recovered.reply(200, remote(sent.copy(version = 4)))
        assertEquals(50.0, remaining.request()?.body?.getDouble("amount"))
    }
}
