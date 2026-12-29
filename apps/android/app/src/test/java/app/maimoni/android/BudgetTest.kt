package app.maimoni.android

import java.time.LocalDate
import java.time.YearMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

fun demoBudget(today: LocalDate = LocalDate.now()): Budget {
    val date = YearMonth.from(today)
    val template = listOf(
        Item("Salário", 8500.0, income = true),
        Item("Aluguel", 2200.0),
        Item("Energia", 180.0, variable = true),
        Item("Cartão de crédito", null, variable = true),
    )
    val base = Budget(
        emptyList(), template, listOf(UserCurrency("BRL", main = true), UserCurrency("EUR")),
        mapOf("BRL" to mapOf("EUR" to 1 / 6.2134), "EUR" to mapOf("BRL" to 6.2134)),
    )
    val months = (0L..5L).map { ago ->
        val month = base.newMonth(date.minusMonths(ago), fromTemplate = true)
        val day = if (ago == 0L) today.dayOfMonth else month.date.lengthOfMonth()
        val spends = buildList {
            for (d in 1 until day) {
                add(Spend(d, 100.0 + d, "Mercado"))
                add(Spend(d, 10.0, "Café"))
                add(Spend(d, 50.0, "Almoço"))
            }
            add(Spend(day, 9.5, "Café"))
            add(Spend(day, 28.6, "Mercado", expression = "18,30+10,30"))
            add(Spend(day, 23.4, "Uber"))
        }
        month.copy(
            items = month.items.map { item ->
                item.copy(
                    amount = item.amount ?: (720.0 + ago * 50),
                    paid = ago != 0L || item.amount != null,
                    needsReview = false,
                )
            },
            activeDay = day,
            spends = spends,
        )
    }
    return base.copy(months = months)
}

class BudgetTest {
    private val today = LocalDate.of(2026, 12, 16)
    private val date = YearMonth.from(today)
    private val demo = demoBudget(today)
    private val month = demo.months.first()

    @Test
    fun dailySpendingChangesTheBalanceAndOnlyRedistributesAfterClosing() {
        val summary = month.summary(today)
        assertEquals(5400.0, summary.net)
        assertEquals(2520.0, summary.spentBefore, 0.0)
        assertEquals(180.0, summary.amount)
        assertEquals(118.5, summary.remaining)
        val updated = month.put(Spend(16, 148.5))
        assertEquals(-30.0, updated.summary(today).remaining)
        assertEquals(178.0, updated.close(today).summary(today).amount)
        assertEquals(178.0, updated.history(today)[16].budget)
        assertEquals(-30.0, updated.history(today)[15].result)
    }

    @Test
    fun laggingDayCatchesUpAndLastDayClosesLeapMonth() {
        val leapDay = LocalDate.of(2024, 2, 29)
        val february = Month(YearMonth.from(leapDay), month.items, activeDay = 24)
        val caughtUp = february.close(leapDay)
        assertEquals(29, caughtUp.summary(leapDay).activeDay)
        assertEquals(1, caughtUp.summary(leapDay).days)
        val closed = caughtUp.close(leapDay)
        assertNull(closed.summary(leapDay).amount)
        assertNull(closed.summary(leapDay).activeDay)
        assertEquals(closed, closed.close(leapDay))
    }

    @Test
    fun unpinnedMonthsFollowCalendar() {
        val empty = Month(date, emptyList())
        assertEquals(16, empty.summary(today).activeDay)
        assertEquals(17, empty.summary(today.plusDays(1)).activeDay)
        assertEquals(1, empty.summary(today.minusMonths(1)).activeDay)
        assertNull(empty.summary(today.plusMonths(1)).activeDay)
    }

    @Test
    fun editedSpendsKeepTheirPositionAndAreConvertedIndividually() {
        val first = Spend(16, 1.0, "Café", "EUR")
        val second = Spend(16, 1.0, "Mercado", "EUR")
        val withSpends = Month(date, emptyList(), rates = month.rates).put(first).put(second)
        assertEquals(12.42, withSpends.summary(today).spentToday, 0.0)
        val edit = first.copy(amount = 2.0)
        val updated = withSpends.put(edit)
        assertEquals(listOf(edit, second), updated.spends)
        assertEquals(listOf(second), updated.remove(first.id).spends)
        assertEquals(12.43, updated.cost(edit))
    }

    @Test
    fun foreignCurrencyNetIsConvertedOnceAndNeedsARateOnlyWhenNonzero() {
        val income = Item("Freela", 2.0, income = true, currency = "EUR")
        val expense = Item("Internet", 1.0, currency = "EUR")
        val plan = Month(date, listOf(income, expense), rates = month.rates)
        assertEquals(6.21, plan.summary(today).net)
        val noRate = plan.copy(rates = emptyMap())
        assertNull(noRate.summary(today).amount)
        assertEquals(0.0, noRate.put(expense.copy(amount = 2.0)).summary(today).net)
    }

    @Test
    fun copyingUsesClosestEarlierMonthAndCurrentTemplateReviewFlags() {
        val variable = demo.template.first { it.variable }
        val changed = demo.put(variable.copy(variable = false))
        val copy = changed.newMonth(date.plusMonths(2), fromTemplate = false, main = "EUR")
        assertEquals(month.items.map { it.amount }, copy.items.map { it.amount })
        assertNotEquals(month.items.first().id, copy.items.first().id)
        assertTrue(copy.items.none { it.paid })
        assertEquals("Cartão de crédito", copy.items.single { it.needsReview }.name)
        assertTrue(copy.spends.isEmpty())
        assertEquals(6.2134, copy.rates["BRL"])
        val fresh = changed.newMonth(date.plusMonths(1), fromTemplate = true)
        assertNull(fresh.items.single { it.needsReview }.amount)
        assertEquals(fresh, changed.put(copy).put(fresh).months[1])
    }

    @Test
    fun promotingAnItemUpdatesItsTemplateUntilUnlinked() {
        val entry = Item("Academia", 99.0, paid = true)
        val saved = demo.promote(month.put(entry), entry)
        val linked = saved.months.first().items.last()
        assertEquals(saved.template.last().id, linked.templateId)
        assertTrue(!saved.template.last().paid)
        val updated = saved.promote(saved.months.first(), linked.copy(amount = 110.0))
        assertEquals(saved.template.size, updated.template.size)
        assertEquals(110.0, updated.template.last().amount)
        val removed = updated.remove(updated.template.last().id)
        assertNull(removed.months.first().items.last().templateId)
        assertEquals(110.0, removed.months.first().items.last().amount)
    }

    @Test
    fun setupKeepsDisabledCurrenciesAndRequiresAnEnabledMainCurrency() {
        val budget = demo.copy(currencies = demo.currencies + UserCurrency("JPY", enabled = false))
        val changed = budget.selectCurrencies(listOf("USD", "EUR"), "EUR")
        assertEquals(listOf("EUR", "USD"), changed.offered)
        assertEquals("EUR", changed.main)
        assertEquals("BRL", changed.months.first().main)
        assertTrue(changed.currencies.single { it.currency == "BRL" }.let { !it.enabled && !it.main })
        assertTrue(changed.currencies.none { it.currency == "JPY" && it.enabled })
        assertTrue(runCatching { budget.selectCurrencies(listOf("USD"), "EUR") }.isFailure)
    }

    @Test
    fun currencyUsageIncludesTemplateBillsDailySpendingAndMonthMain() {
        val plan = Month(date, listOf(Item("Aluguel", 1200.0, currency = "USD")), listOf(Spend(2, 25.0, currency = "JPY")))
        val budget = Budget(listOf(plan), listOf(Item("Luz", 35.0, currency = "EUR")))
        assertTrue(listOf("USD", "BRL", "JPY", "EUR").all(budget::uses))
        assertTrue(!budget.uses("CAD"))
    }

    @Test
    fun offeredCurrenciesPutTheMainFirstAndNeverOfferDisabledOnes() {
        val budget = demo.copy(currencies = listOf(
            UserCurrency("AUD", enabled = false),
            UserCurrency("BRL"),
            UserCurrency("USD"),
            UserCurrency("EUR", main = true),
        ))
        assertEquals(listOf("EUR", "BRL", "USD"), budget.offered)
        val next = budget.newMonth(date.plusMonths(1), true)
        assertEquals("EUR", next.main)
        assertEquals("BRL", month.main)
        assertEquals(6.2134, next.rates["BRL"])
    }

    @Test
    fun reorderingKeepsOtherCurrencyAndIncomeSlots() {
        val first = Item("Aluguel", 1200.0)
        val second = Item("Energia", 120.0)
        val third = Item("Água", 60.0)
        val income = Item("Salário", 5000.0, income = true)
        val euro = Item("Streaming", 9.99, currency = "EUR")
        val budget = demo.copy(template = listOf(first, income, second, euro, third))
        val updated = budget.move(third, 0)
        assertEquals(listOf(third, income, first, euro, second), updated.template)
        assertEquals(budget, updated.move(third, 2))
        assertEquals(listOf("Água", "Salário", "Aluguel", "Streaming", "Energia"),
            updated.newMonth(date.plusMonths(1), true).items.map { it.name })
    }

    @Test
    fun lockedRatesOverrideRefreshedQuotesForBothBillsAndSpending() {
        val original = Month(date, listOf(Item("Freela", 100.0, income = true, currency = "USD")))
            .put(Spend(16, 10.0, currency = "USD"))
        val locked = original.lockRate("USD", 0.25)
        val updated = demo.put(locked).withLiveRates(mapOf("BRL" to mapOf("USD" to 0.20))).months.first()
        assertEquals(400.0, updated.summary(today).net)
        assertEquals(40.0, updated.summary(today).spentToday, 0.0)
        val live = updated.lockRate("USD", null)
        assertEquals(500.0, live.summary(today).net)
        assertEquals(50.0, live.summary(today).spentToday, 0.0)
        assertEquals(live, live.lockRate("USD", 0.0))
        assertEquals(live, live.lockRate("BRL", 1.0))
    }

    @Test
    fun monthlyBreakdownShowsForeignNetWithoutConvertingItTwice() {
        val plan = Month(
            date,
            items = listOf(
                Item("Salário", 5000.0, income = true),
                Item("Freela", 100.0, income = true, currency = "EUR"),
                Item("Assinatura", 18.0, currency = "EUR"),
            ),
            rates = mapOf("EUR" to 0.25),
        )
        val summary = plan.summary(today)
        assertEquals(CurrencyTotals(100.0, 18.0, 82.0, 328.0, 0.0, 18.0, 0), summary.totals["EUR"])
        assertEquals(5328.0, summary.net)
        assertEquals(333.0, summary.amount)
        assertEquals("0,00005512", formatRate(0.00005512))
        assertEquals("5,8686", formatRate(5.8686))
    }

    @Test
    fun matchesTheSharedOctoberBudgetAndUsesTheMonthsOwnCurrency() {
        val bills = listOf(1250.99, 800.0, 2000.0, 0.0, 360.0, 1200.5, 3000.0, 650.49)
        val euros = listOf(50.0, 75.5, 90.0, 1000.0, 45.0, 7.99, 4.99, 20.99, 14.98, 60.55)
        val october = Month(
            date = YearMonth.of(2026, 10),
            main = "EUR",
            rates = mapOf("BRL" to 5.868553),
            items = listOf(Item("Salário", 20000.5, income = true)) +
                bills.map { Item("Conta", it) } + euros.map { Item("Conta", it, currency = "EUR") },
        )
        val day = LocalDate.of(2026, 10, 3)
        val summary = october.summary(day)
        assertEquals(10738.52, summary.totals.getValue("BRL").net, 0.0)
        assertEquals(1829.84, summary.converted)
        assertEquals(459.84, summary.net)
        assertEquals(15.86, summary.amount)
        val reais = october.copy(main = "BRL", rates = mapOf("EUR" to 0.17))
        assertEquals(2679.7, reais.summary(day).net)
    }

    @Test
    fun paidAndPendingCountOnlyBillsAndUnresolvedIncludesMissingIncome() {
        val plan = Month(date, listOf(
            Item("Freela", null, income = true),
            Item("Salário", 2000.0, income = true, paid = true),
            Item("Energia", 150.0, needsReview = true),
            Item("Internet", 80.0, paid = true),
        ))
        val total = plan.summary(today).totals.getValue("BRL")
        assertEquals(80.0, total.paid, 0.0)
        assertEquals(150.0, total.pending, 0.0)
        assertEquals(2, total.unresolved)
    }

    @Test
    fun undoingACloseKeepsLaterSpendingAndIgnoresUnquotedSpendsUntilRatesArrive() {
        val foreign = Spend(16, 0.0, currency = "EUR")
        val plan = Month(date, month.items, listOf(
            foreign, Spend(16, 11.0, currency = "EUR"), Spend(17, 40.0), Spend(16, -5.0),
        ), activeDay = 16)
        assertNull(plan.cost(foreign))
        val missing = plan.summary(today)
        assertEquals(40.0, missing.spentBefore, 0.0)
        assertEquals(35.0, missing.spentTotal, 0.0)
        assertEquals(335.0, missing.amount)
        val updated = plan.lockRate("EUR", 0.2)
        assertEquals(90.0, updated.summary(today).spentTotal, 0.0)
        assertEquals(285.0, updated.history(today)[15].result)
        assertEquals(354.0, updated.history(today)[16].budget)
    }

    @Test
    fun currenciesWithoutMinorUnitsRoundHalfAwayFromZeroForDisplay() {
        assertEquals(money(13.0, "JPY"), money(12.5, "JPY"))
        assertEquals(money(-13.0, "JPY"), money(-12.5, "JPY"))
    }

    @Test
    fun expenseAndIncomeRequirePositiveInputAndPreserveExistingRounding() {
        for (income in listOf(false, true)) {
            assertNull(spendAmount("10-20", income))
            assertNull(spendAmount("3-3", income))
        }
        val old = Spend(1, -0.12, "Troco", expression = "1-9/8")
        assertEquals(Amount(-0.12, "1-9/8"), spendAmount(old.amountText(), true, old))
        assertEquals(Amount(-3.0, null), spendAmount("3", true, old))
    }

    @Test
    fun dailyIncomeRoundTripsExpressionsAndIncreasesRemainingBalance() {
        val income = requireNotNull(spendAmount("12,5+3", true))
        val entry = Spend(16, income.value, expression = income.expression)
        assertEquals(-15.5, entry.amount, 0.0)
        assertEquals("-(12,5+3)", entry.expression)
        assertEquals("12,5+3", entry.amountText())
        assertEquals(income, spendAmount(entry.amountText(), entry.income))
        val summary = month.put(entry).summary(today)
        assertEquals(15.5, summary.incomeToday, 0.0)
        assertEquals(134.0, summary.remaining)
        assertEquals(46.0, summary.spentToday, 0.0)
    }

    @Test
    fun expressionsAcceptBrazilianMoneyAndKeepOnlyCalculations() {
        assertEquals(Amount(2500.0, null), parseAmount("R$ 2.500"))
        assertEquals(Amount(-12.5, null), parseAmount("-12.50"))
        val input = "(1.250,50 + 1,50) / 2 - 3 * 4"
        assertEquals(Amount(614.0, input), parseAmount("=$input"))
        assertEquals(-1.12, parseAmount("-9/8")?.value)
        for (invalid in listOf("", "1+", "1/0", "1,2,3", "(3+4", "4foo", "1".repeat(201))) {
            assertNull(invalid, parseAmount(invalid))
        }
    }
}
