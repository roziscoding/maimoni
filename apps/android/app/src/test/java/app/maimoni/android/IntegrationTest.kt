package app.maimoni.android

import java.time.YearMonth
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test

// Only mise run android:integration supplies both values. Never use the device or release URL.
class IntegrationTest {
    private lateinit var url: String
    private val password = "android test account"
    private val date = YearMonth.of(2026, 11)

    @Before
    fun verifyFixture() {
        val run = System.getenv("MAIMONI_INTEGRATION_ID")
        assumeTrue(!run.isNullOrBlank())
        val port = requireNotNull(System.getenv("MAIMONI_INTEGRATION_PORT")).toInt()
        url = "http://127.0.0.1:$port"
        val marker = runBlocking { Http(baseUrl = url).request("GET", "/integration-id").data as JSONObject }
        assertEquals(run, marker.getString("run"))
    }

    private suspend fun register(name: String): Session =
        signInEmail("$name@example.org", password, name, Http(baseUrl = url))

    private suspend fun Http.drain(queue: SyncState): SyncState {
        var state = queue
        repeat(15) {
            val write = state.request() ?: return state
            state = try {
                state.reply(200, send(write).data as? JSONObject)
            } catch (failure: ApiException) {
                if (failure.status !in listOf(400, 404, 409)) throw failure
                state.reply(failure.status, failure.data)
            }
        }
        error("Pending edits did not settle")
    }

    @Test
    fun changesPasswordFromTheEmailLinkOnlyOnce() = runBlocking {
        val account = register("reset")
        val http = Http(baseUrl = url)
        requestPasswordReset(account.email, http)
        val headers = mapOf("X-Test-Run" to requireNotNull(System.getenv("MAIMONI_INTEGRATION_ID")))
        val mail = http.request("GET", "/integration-mail", headers = headers).data as JSONObject
        val link = requireNotNull(passwordLink(mail.getString("link"), "http://localhost:3000"))
        assertFalse(link.welcome)
        val token = requireNotNull(link.token)
        http.resetPassword(token, "changed password")
        assertNull(Http(account.token, url).checkSession())
        val loggedIn = signInEmail(account.email, "changed password", null, http)
        assertEquals(account.id, loggedIn.id)
        val failure = runCatching { http.resetPassword(token, password) }.exceptionOrNull()
        assertEquals("INVALID_TOKEN", (failure as ApiException).code)
    }

    @Test
    fun adminManagesOtherUsersAndMembersCannotListAccounts() = runBlocking {
        val member = register("member")
        assertFalse(member.admin)
        val denied = runCatching { Http(member.token, url).members(0, "") }.exceptionOrNull()
        assertEquals(403, (denied as ApiException).status)
        val owner = signInEmail("admin@example.org", requireNotNull(System.getenv("MAIMONI_TEST_PASSWORD")), null, Http(baseUrl = url))
        val admin = Http(owner.token, url)
        assertTrue(requireNotNull(admin.checkSession()).admin)
        val email = "managed@example.org"
        admin.manage(UserAction.Create, null, "Managed", email, password)
        val user = admin.members(0, email).first.single()
        admin.manage(UserAction.Promote, user)
        assertTrue(admin.members(0, email).first.single().admin)
        admin.manage(UserAction.Demote, user)
        admin.manage(UserAction.Ban, user, reason = "Test")
        assertTrue(admin.members(0, email).first.single().banned)
        admin.manage(UserAction.Unban, user)
        admin.manage(UserAction.Delete, user)
        assertEquals(0, admin.members(0, email).second)
    }

    @Test
    fun retrievesRatesForTheRequestedBase() = runBlocking {
        val account = register("rates")
        val (quotes, info) = rates("BRL", Http(account.token, baseUrl = url))
        assertEquals(6.0, quotes.getValue("EUR"), 0.0)
        assertFalse("BRL" in quotes)
        assertEquals("frankfurter", info.source)
        assertFalse(info.stale)
    }

    @Test
    fun signUpOnboardAndRevokeSessions() = runBlocking {
        val account = register("auth")
        val first = Http(account.token, baseUrl = url)
        assertFalse(requireNotNull(first.checkSession()).onboarded)
        first.finishOnboarding()
        val login = signInEmail(account.email, password, null, Http(baseUrl = url))
        assertEquals(account.id, login.id)
        assertTrue(login.onboarded)
        val second = Http(login.token, baseUrl = url)
        first.request("DELETE", "/sessions")
        assertNull(second.checkSession())
        assertEquals(account.id, first.checkSession()?.id)
        first.signOut()
        first.signOut()
        assertNull(first.checkSession())
    }

    @Test
    fun importPreservesLinksAndRequiresAnExplicitChoiceWhenTheAccountHasData() = runBlocking {
        val account = register("move")
        val http = Http(account.token, baseUrl = url)
        val local = Budget(
            emptyList(), listOf(Item("Energia", 36.0, variable = true)),
            listOf(UserCurrency("BRL", main = true), UserCurrency("EUR")),
        )
        val month = local.newMonth(date, true).put(Spend(3, 9.5, "Café", "EUR")).lockRate("EUR", 0.16)
        val initial = http.importLocal(account.id, local.put(month), null)
        assertEquals(initial.template.single().id, initial.months.single().items.single().templateId)
        assertEquals(month.lockedRates, initial.months.single().lockedRates)
        assertTrue(requireNotNull(http.checkSession()).onboarded)
        val incoming = local.copy(template = emptyList()).put(Month(date, emptyList()).put(Spend(8, 25.0, "Táxi")))
        val conflict = try {
            http.importLocal(account.id, incoming, null)
            error("Overwrote account without choosing an import strategy")
        } catch (failure: ApiException) {
            failure.status
        }
        assertEquals(409, conflict)
        assertEquals(initial, http.snapshot(account.id))
        assertEquals(initial, http.importLocal(account.id, incoming, "account"))
        val merged = http.importLocal(account.id, incoming, "merge")
        assertEquals(listOf("Café", "Táxi"), merged.months.single().spends.map { it.note })
        assertEquals(merged, http.importLocal(account.id, incoming, "merge"))
        val backup = importBudget(http.request("GET", "/data/export").data as JSONObject)
        assertEquals(merged.months.single().spends, backup.months.single().spends)
        val replaced = http.importLocal(account.id, incoming, "local")
        assertEquals("Táxi", replaced.months.single().spends.single().note)
        assertTrue(replaced.template.isEmpty())
        assertEquals(replaced, http.snapshot(account.id))
    }

    @Test
    fun staleMonthCannotDeleteOrAddSpendingToItsReplacement() = runBlocking {
        val account = register("replacement")
        val http = Http(account.token, url)
        val local = Budget(emptyList(), emptyList(), listOf(UserCurrency("BRL", main = true)))
        val before = http.importLocal(account.id, local.put(Month(date, emptyList())), null)
        val old = before.months.single()
        val delete = requireNotNull(onlineRequest(before, before.copy(months = emptyList())))
        http.send(delete)
        http.send(requireNotNull(onlineRequest(local, local.put(local.newMonth(date, true)))))
        val replacement = http.snapshot(account.id)
        assertTrue(old.id != replacement.months.single().id)
        val pending = SyncState(before).change(before.put(old.put(Spend(1, 7.0, "Café"))))
        assertTrue(http.drain(pending).conflicts.isNotEmpty())
        val failure = runCatching { http.send(delete) }.exceptionOrNull()
        assertEquals(404, (failure as ApiException).status)
        assertEquals(replacement, http.snapshot(account.id))
    }

    @Test
    fun syncRestoresOfflineEditsAndResolvesAStaleVersionAgainstTheServer() = runBlocking {
        val account = register("offline")
        val http = Http(account.token, baseUrl = url)
        suspend fun pull() = http.snapshot(account.id)
        val empty = pull()
        http.send(requireNotNull(onlineRequest(empty, empty.selectCurrencies(listOf("BRL", "EUR"), "BRL"))))
        val configured = pull()
        val item = Item("Aluguel", 1500.0)
        val template = http.drain(SyncState(configured).change(configured.put(item))).budget
        http.send(requireNotNull(onlineRequest(template, template.put(template.newMonth(date, true)))))
        val before = pull()
        val month = before.months.single()
        val rent = month.items.single()
        assertEquals(item.id, rent.templateId)
        val changed = month.copy(note = "Novembro", activeDay = 4).put(rent.copy(paid = true))
        val synced = http.drain(SyncState(before).change(before.put(changed)))
        assertTrue(synced.conflicts.isEmpty())
        val updated = pull()
        assertEquals(4, updated.months.single().activeDay)
        assertTrue(updated.months.single().items.single().paid)

        val spend = Spend(4, 15.0, "Mercado")
        val open = updated.months.single()
        val pending = SyncState(updated).change(updated.put(open.put(spend)))
        // The app closed after the server had accepted the POST but before its response was saved.
        http.send(requireNotNull(pending.request()))
        val recovered = readSync(JSONObject(pending.json().toString()))
        val replayed = http.drain(recovered)
        assertTrue(replayed.conflicts.isEmpty())
        val shared = pull()
        val original = shared.months.single().spends.single()
        assertEquals(spend.id, original.id)
        val mine = original.copy(amount = 31.0, expression = "30+1", note = "Feira")
        val theirs = original.copy(amount = 28.0)
        fun edit(row: Spend) = SyncState(shared).change(shared.put(shared.months.single().put(row)))
        assertTrue(http.drain(edit(theirs)).conflicts.isEmpty())
        val conflict = http.drain(edit(mine))
        val saved = readSync(JSONObject(conflict.json().toString())).pull(pull())
        val pendingConflict = saved.conflicts.single()
        assertTrue(pendingConflict.canKeep)
        assertEquals("Feira", saved.budget.months.single().spends.single().note)
        assertEquals(theirs.amount, saved.budget.months.single().spends.single().amount, 0.0)
        val resolved = http.drain(saved.resolve(pendingConflict, keepMine = true))
        assertTrue(resolved.conflicts.isEmpty())
        val settled = pull()
        val confirmed = settled.months.single().spends.single()
        assertTrue(confirmed.version > original.version)
        assertEquals(mine.amount, confirmed.amount, 0.0)
        assertEquals(mine.expression, confirmed.expression)
        val deletion = SyncState(settled).change(settled.put(settled.months.single().remove(confirmed.id)))
        assertTrue(http.drain(deletion).conflicts.isEmpty())
        assertTrue(pull().months.single().spends.isEmpty())
    }
}
