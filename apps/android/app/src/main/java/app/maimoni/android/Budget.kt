package app.maimoni.android

import java.io.Serializable
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.util.Currency
import java.util.Locale
import java.util.UUID
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.log10

val supportedCurrencies = listOf(
    "AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD",
    "HUF", "IDR", "ILS", "INR", "ISK", "JPY", "KRW", "MXN", "MYR", "NOK",
    "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
)

data class UserCurrency(
    val currency: String,
    val enabled: Boolean = true,
    val main: Boolean = false,
    val inUse: Boolean = false,
) : Serializable

data class Item(
    val name: String,
    val amount: Double?,
    val income: Boolean = false,
    val currency: String = "BRL",
    val paid: Boolean = false,
    val variable: Boolean = false,
    val expression: String? = null,
    val id: String = UUID.randomUUID().toString(),
    val needsReview: Boolean = false,
    val templateId: String? = null,
    val version: Int = 1,
) : Serializable

data class Spend(
    val day: Int,
    val amount: Double,
    val note: String = "",
    val currency: String = "BRL",
    val expression: String? = null,
    val id: String = UUID.randomUUID().toString(),
    val createdAt: String = Instant.now().toString(),
    val version: Int = 1,
) : Serializable {
    val income: Boolean get() = amount < 0
}

private fun <T> List<T>.put(entry: T, matches: (T) -> Boolean): List<T> {
    val index = indexOfFirst(matches)
    return if (index < 0) this + entry else toMutableList().apply { set(index, entry) }
}

data class RateInfo(val source: String, val fetchedAt: Instant, val stale: Boolean) : Serializable {
    fun fresh(now: Instant) = !stale && fetchedAt.truncatedTo(java.time.temporal.ChronoUnit.DAYS) ==
        now.truncatedTo(java.time.temporal.ChronoUnit.DAYS)
}

data class Budget(
    val months: List<Month>,
    val template: List<Item>,
    val currencies: List<UserCurrency> = emptyList(),
    val liveRates: Map<String, Map<String, Double>> = emptyMap(),
    val rateInfo: Map<String, RateInfo> = emptyMap(),
) : Serializable {
    val offered: List<String>
        get() = currencies.filter { it.enabled }
            .sortedWith(compareByDescending<UserCurrency> { it.main }.thenBy { it.currency })
            .map { it.currency }
    val main: String get() = offered.firstOrNull() ?: "BRL"

    fun uses(code: String): Boolean = template.any { it.currency == code } || months.any { month ->
        month.main == code || month.items.any { it.currency == code } || month.spends.any { it.currency == code }
    }

    fun selectCurrencies(selected: List<String>, principal: String): Budget {
        require(principal in selected)
        val enabled = selected.distinct().map { UserCurrency(it, main = it == principal, inUse = uses(it)) }
        val disabled = currencies.filter { it.currency !in selected && (!it.enabled || uses(it.currency)) }
        return copy(currencies = enabled + disabled.map { it.copy(main = false, enabled = false) })
    }

    fun withLiveRates(rates: Map<String, Map<String, Double>>) = copy(
        liveRates = rates,
        months = months.map { it.copy(rates = rates[it.main].orEmpty()) },
    )

    /** Only siblings of the same currency and kind trade places in the global order. */
    fun move(item: Item, to: Int): Budget {
        val siblings = template.filter { it.currency == item.currency && it.income == item.income }.toMutableList()
        val from = siblings.indexOfFirst { it.id == item.id }
        if (from == to || from < 0 || to !in siblings.indices) return this
        siblings.add(to, siblings.removeAt(from))
        val ordered = siblings.iterator()
        return copy(template = template.map {
            if (it.currency == item.currency && it.income == item.income) ordered.next() else it
        })
    }

    fun put(month: Month) = copy(
        months = months.put(month) { it.date == month.date }.sortedByDescending { it.date },
    )

    fun put(item: Item) = copy(template = template.put(item) { it.id == item.id })

    fun remove(id: String) = copy(
        template = template.filterNot { it.id == id },
        months = months.map { month ->
            month.copy(items = month.items.map { item ->
                if (item.templateId == id) item.copy(templateId = null, variable = false) else item
            })
        },
    )

    fun promote(month: Month, item: Item): Budget {
        val original = template.find { it.id == item.templateId }
        val entry = Item(
            name = item.name,
            amount = item.amount,
            currency = item.currency,
            income = item.income,
            expression = item.expression,
            variable = original?.variable ?: false,
            id = original?.id ?: UUID.randomUUID().toString(),
            version = original?.version ?: 1,
        )
        return put(entry).put(month.put(item.copy(templateId = entry.id)))
    }

    fun newMonth(date: YearMonth, fromTemplate: Boolean, main: String = this.main): Month {
        val source = if (fromTemplate) template else months.filter { it.date < date }.maxBy { it.date }.items
        val items = source.map { item ->
            val templateId = if (fromTemplate) item.id else item.templateId
            val variable = template.any { it.id == templateId && it.variable }
            item.copy(
                id = UUID.randomUUID().toString(),
                paid = false,
                variable = variable,
                needsReview = variable,
                templateId = templateId,
                version = 1,
            )
        }
        return Month(date, items, main = main, rates = liveRates[main].orEmpty(), fromTemplate = fromTemplate)
    }
}

data class CurrencyTotals(
    val income: Double,
    val expenses: Double,
    val net: Double,
    val converted: Double?,
    val paid: Double,
    val pending: Double,
    val unresolved: Int,
)

data class Summary(
    val income: Double,
    val expenses: Double,
    val net: Double?,
    val activeDay: Int?,
    val days: Int,
    val spentBefore: Double,
    val spentToday: Double,
    val amount: Double?,
    val remaining: Double?,
    val incomeToday: Double,
    val totals: Map<String, CurrencyTotals>,
    val converted: Double?,
    val spentTotal: Double,
)

data class DayResult(val day: Int, val budget: Double?, val spent: Double, val result: Double?)

data class Month(
    val date: YearMonth,
    val items: List<Item>,
    val spends: List<Spend> = emptyList(),
    val activeDay: Int? = null,
    val main: String = "BRL",
    val rates: Map<String, Double> = emptyMap(),
    val note: String = "",
    val lockedRates: Map<String, Double> = emptyMap(),
    val id: String = UUID.randomUUID().toString(),
    val createdAt: String = Instant.now().toString(),
    val version: Int = 1,
    val fromTemplate: Boolean = true,
) : Serializable {
    val effectiveRates: Map<String, Double> get() = (rates + lockedRates) - main
    val otherCurrencies: List<String>
        get() = (items.map { it.currency } + spends.map { it.currency }).distinct().sorted() - main

    fun lockRate(currency: String, value: Double?): Month {
        if (currency == main || (value != null && (!value.isFinite() || value <= 0))) return this
        return copy(lockedRates = if (value == null) lockedRates - currency else lockedRates + (currency to value))
    }

    fun put(item: Item) = copy(items = items.put(item) { it.id == item.id })

    fun put(spend: Spend) = copy(spends = spends.put(spend) { it.id == spend.id })

    fun remove(id: String) = copy(
        items = items.filterNot { it.id == id },
        spends = spends.filterNot { it.id == id },
    )

    // null follows the calendar until the first close. Last day + 1 marks a closed month.
    private fun openDay(today: LocalDate): Int? {
        val current = YearMonth.from(today)
        if (date < current) return null
        val day = activeDay ?: if (date == current) today.dayOfMonth else 1
        return day.takeIf { it <= date.lengthOfMonth() }
    }

    fun close(today: LocalDate = LocalDate.now()): Month {
        val day = openDay(today) ?: return this
        val next = if (date == YearMonth.from(today)) maxOf(day + 1, today.dayOfMonth) else day + 1
        return copy(activeDay = next)
    }

    private fun convert(value: Double, currency: String): Double? {
        if (currency == main) return value
        val rate = (lockedRates[currency] ?: rates[currency])?.takeIf { it > 0 } ?: return null
        return cents(value / rate)
    }

    fun cost(spend: Spend): Double? = convert(spend.amount, spend.currency)

    // Mirror packages/shared/src/summary.ts: convert each currency's net once and each spend separately.
    fun summary(today: LocalDate = LocalDate.now()): Summary {
        val groups = items.groupBy { it.currency }
        val totals = (otherCurrencies + main).associateWith { currency ->
            val group = groups[currency].orEmpty()
            val (earnings, bills) = group.partition { it.income }
            val credit = cents(earnings.sumOf { it.amount ?: 0.0 })
            val debit = cents(bills.sumOf { it.amount ?: 0.0 })
            val net = cents(credit - debit)
            CurrencyTotals(
                credit, debit, net, if (net == 0.0) 0.0 else convert(net, currency),
                paid = cents(bills.filter { it.paid }.sumOf { it.amount ?: 0.0 }),
                pending = cents(bills.filterNot { it.paid }.sumOf { it.amount ?: 0.0 }),
                unresolved = group.count { it.amount == null || it.needsReview },
            )
        }
        val income = totals.entries.sumOf { (code, total) -> convert(total.income, code) ?: 0.0 }
        val expenses = totals.entries.sumOf { (code, total) -> convert(total.expenses, code) ?: 0.0 }
        val converted = if (totals.values.any { it.converted == null }) null
            else cents(totals.entries.sumOf { (code, total) -> if (code == main) 0.0 else requireNotNull(total.converted) })
        val net = converted?.let { cents(totals.getValue(main).net + it) }
        val day = openDay(today)
        val days = if (day == null) 0 else date.lengthOfMonth() - day + 1
        var before = 0.0
        var spent = 0.0
        var received = 0.0
        var spentTotal = 0.0
        for (spend in spends) {
            val value = cost(spend) ?: continue
            spentTotal += value
            if (spend.day == day) {
                spent += value
                if (value < 0) received -= value
            } else before += value
        }
        val amount = if (net != null && days > 0) cents((net - before) / days) else null
        return Summary(
            cents(income), cents(expenses), net, day, days, cents(before), cents(spent),
            amount, amount?.let { cents(it - spent) }, cents(received), totals, converted, cents(spentTotal),
        )
    }

    fun history(today: LocalDate = LocalDate.now()): List<DayResult> {
        val summary = summary(today)
        val total = date.lengthOfMonth()
        val open = summary.activeDay
        val spent = DoubleArray(total + 1)
        for (entry in spends) spent[entry.day] += cost(entry) ?: 0.0
        val projected = if (open != null && open < total && summary.net != null) {
            cents((summary.net - spent.sum()) / (total - open))
        } else null
        var before = 0.0
        return (1..total).map { day ->
            val result = when {
                day == open -> DayResult(day, summary.amount, summary.spentToday, summary.remaining)
                open != null && day > open -> DayResult(day, projected, cents(spent[day]), projected)
                else -> {
                    val budget = summary.net?.let { cents((it - before) / (total - day + 1)) }
                    val used = cents(spent[day])
                    DayResult(day, budget, used, budget?.let { cents(it - used) })
                }
            }
            before += spent[day]
            result
        }
    }
}

private val locale = Locale.forLanguageTag("pt-BR")

fun formatRate(value: Double): String {
    val decimals = if (value >= 1 || value == 0.0) 4 else (3 - floor(log10(value)).toInt()).coerceIn(4, 20)
    return String.format(locale, "%.${decimals}f", value)
}

fun money(value: Double?, currency: String = "BRL"): String {
    if (value == null) return "—"
    val unit = Currency.getInstance(currency)
    return NumberFormat.getCurrencyInstance(locale).apply {
        this.currency = unit
        roundingMode = RoundingMode.HALF_UP
        maximumFractionDigits = unit.defaultFractionDigits
        minimumFractionDigits = maximumFractionDigits
    }.format(value)
}

private fun cents(value: Double) = floor(value * 100 + 0.5) / 100

data class Amount(val value: Double, val expression: String?)

/** Expenses are positive and income is negative on the wire, including the expression. */
fun spendAmount(input: String, income: Boolean, original: Spend? = null): Amount? {
    // Editing a note must not re-round a legacy signed expression after reversing its sign.
    if (original != null && original.income == income && original.amountText() == input)
        return Amount(original.amount, original.expression)
    val amount = parseAmount(input) ?: return null
    if (amount.value <= 0) return null
    if (!income) return amount
    if ((amount.expression?.length ?: 0) > 197) return null
    return Amount(-amount.value, amount.expression?.let { "-($it)" })
}

fun Spend.amountText(): String {
    val text = expression ?: return String.format(locale, "%.2f", abs(amount))
    if (!income) return text
    if (text.startsWith("-(") && text.endsWith(")")) {
        val inner = text.substring(2, text.lastIndex)
        if (parseAmount(inner)?.value == -amount) return inner
    }
    return if (text.length <= 197) "-($text)" else String.format(locale, "%.2f", abs(amount))
}

private val ignored = Regex("""R\$|\p{Sc}|\s+""")
private val number = Regex("""^(?:\d+(?:[.,]\d+)*|[.,]\d+)""")
private val thousands = Regex("""\d{1,3}(?:\.\d{3})+""")
private val operation = Regex("""\d\s*[-+*/]|[()]""")

fun parseAmount(text: String): Amount? {
    val input = text.trim().removePrefix("=")
    if (input.length > 200) return null
    val source = input.replace(ignored, "")
    val parser = Expression(source)
    val value = parser.sum() ?: return null
    if (parser.index != source.length || !value.isFinite() || abs(value) > 999_999_999_999.99) return null
    return Amount(cents(value), input.takeIf { operation.containsMatchIn(it) })
}

private class Expression(private val source: String) {
    var index = 0
        private set

    private fun peek() = source.getOrNull(index)

    private fun factor(): Double? {
        when (val sign = peek()) {
            '-', '+' -> {
                index++
                val value = factor() ?: return null
                return if (sign == '-') -value else value
            }
            '(' -> {
                index++
                val value = sum() ?: return null
                if (peek() != ')') return null
                index++
                return value
            }
        }
        val token = number.find(source.substring(index))?.value ?: return null
        index += token.length
        // As in the spreadsheet, 2.500 means two thousand five hundred.
        val digits = if (',' in token || thousands.matches(token)) token.replace(".", "") else token
        return digits.replace(',', '.').toDoubleOrNull()
    }

    private fun product(): Double? {
        var value = factor() ?: return null
        while (peek() == '*' || peek() == '/') {
            val op = source[index++]
            val right = factor() ?: return null
            value = if (op == '*') value * right else value / right
        }
        return value
    }

    fun sum(): Double? {
        var value = product() ?: return null
        while (peek() == '+' || peek() == '-') {
            val op = source[index++]
            val right = product() ?: return null
            value = if (op == '+') value + right else value - right
        }
        return value
    }
}
