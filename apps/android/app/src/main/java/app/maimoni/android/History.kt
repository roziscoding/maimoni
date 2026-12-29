package app.maimoni.android

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.roundToLong
import kotlinx.coroutines.launch

private val monthFormat = DateTimeFormatter.ofPattern("MMMM 'de' yyyy", portuguese)
private val dayFormat = DateTimeFormatter.ofPattern("EEEE, d 'de' MMMM", portuguese)

@Composable
@OptIn(ExperimentalMaterial3Api::class)
internal fun History(
    budget: Budget,
    expanded: Boolean,
    onBack: () -> Unit,
    refreshing: Boolean,
    onRefresh: (String) -> Unit,
    onChange: (Month) -> Unit,
) {
    var date by rememberSaveable { mutableStateOf(YearMonth.now()) }
    val month = budget.months.find { it.date == date } ?: budget.months.firstOrNull()
    var picking by rememberSaveable { mutableStateOf(false) }
    var statement by rememberSaveable { mutableStateOf(false) }
    Column {
        Heading("Histórico", month?.date?.format(monthFormat), onBack) {
            if (budget.months.size > 1) {
                Box {
                    IconButton(onClick = { picking = true }) {
                        Icon(Icons.Rounded.CalendarMonth, "Escolher mês")
                    }
                    DropdownMenu(expanded = picking, onDismissRequest = { picking = false }) {
                        budget.months.sortedByDescending { it.date }.forEach { option ->
                            DropdownMenuItem(
                                text = { Text(option.date.format(monthFormat)) },
                                trailingIcon = {
                                    if (option.date == month?.date) Icon(Icons.Rounded.Check, "Mês selecionado")
                                },
                                onClick = {
                                    date = option.date
                                    picking = false
                                },
                            )
                        }
                    }
                }
            }
        }
        if (month == null) {
            Text("Nenhum mês disponível.", Modifier.padding(20.dp))
        } else key(month.id) {
            PullToRefreshBox(isRefreshing = refreshing, onRefresh = { onRefresh(month.main) }) {
                MonthHistory(month, budget.offered, expanded, statement, { statement = it }, onChange)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MonthHistory(
    month: Month,
    offered: List<String>,
    expanded: Boolean,
    statement: Boolean,
    onStatement: (Boolean) -> Unit,
    onChange: (Month) -> Unit,
) {
    val summary = month.summary()
    val days = month.history()
    val open = summary.activeDay
    var selected by rememberSaveable { mutableIntStateOf(open ?: month.spends.maxOfOrNull { it.day } ?: 1) }
    var viewing by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    val groups = month.spends.sortedWith(compareByDescending<Spend> { it.day }.thenBy { it.createdAt }).groupBy { it.day }
    val snacks = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val latest by rememberUpdatedState(month)
    val update by rememberUpdatedState(onChange)
    var currency by rememberSaveable(selected) { mutableStateOf<String?>(null) }

    fun remove(spend: Spend) {
        onChange(month.remove(spend.id))
        scope.launch {
            snacks.currentSnackbarData?.dismiss()
            val result = snacks.showSnackbar("Lançamento apagado", "Desfazer", duration = SnackbarDuration.Long)
            if (result == SnackbarResult.ActionPerformed) {
                update(latest.put(Spend(spend.day, spend.amount, spend.note, spend.currency, spend.expression)))
            }
        }
    }

    if (groups.isEmpty() && open == null) {
        Box(Modifier.fillMaxSize()) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Icon(Icons.Rounded.CalendarToday, null, Modifier.size(38.dp))
                Text("Nenhum lançamento em ${month.date.format(monthFormat)}.", style = MaterialTheme.typography.titleMedium)
                Text(
                    "O histórico mostra os dias dos meses em que você fez lançamentos em Hoje.",
                    textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            SnackbarHost(snacks, Modifier.align(Alignment.BottomCenter))
        }
        return
    }

    val controls: @Composable () -> Unit = {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val closed = days.take((open ?: days.size + 1) - 1).filter { it.result != null }
            if (summary.net == null) {
                Text("Falta uma cotação para calcular o saldo.")
            } else if (closed.isEmpty()) {
                Text("Nenhum dia fechado ainda.")
            } else {
                // A day's remainder is redistributed; adding those remainders would count it twice.
                val balance = summary.net * closed.size / days.size - closed.sumOf { it.spent }
                val within = closed.count { requireNotNull(it.result) >= 0 }
                Text(
                    signed(balance, month.main), style = MaterialTheme.typography.headlineMedium,
                    color = if (balance < 0) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    "Saldo dos dias fechados · $within de ${closed.size} dentro do limite",
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Choices(listOf("Calendário", "Extrato"), if (statement) 1 else 0) {
                viewing = false
                onStatement(it == 1)
            }
            if (!statement) {
                Calendar(month, days, open, if (expanded || viewing) selected else null) {
                    selected = it
                    viewing = true
                }
            }
        }
    }

    val sheet = !expanded && viewing && !statement
    val details: @Composable () -> Unit = {
        key(selected) {
            val day = days[selected - 1]
            val entries = groups[selected].orEmpty()
            LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(bottom = 24.dp)) {
                item {
                    DaySummary(month, day, open, entries)
                    if (entries.isEmpty() && (open == null || selected <= open)) {
                        Text("Nenhum lançamento neste dia.", Modifier.padding(vertical = 16.dp))
                    }
                }
                transactions(month, entries, { editing = it.id }, ::remove)
                if (offered.isNotEmpty() && (open == null || selected < open)) item {
                    Button(
                        onClick = { editing = "" },
                        modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp).heightIn(min = 48.dp),
                    ) {
                        Icon(Icons.Rounded.Add, null)
                        Text("Lançar um gasto que faltou")
                    }
                }
            }
        }
    }
    Box(Modifier.fillMaxSize()) {
        key(statement) {
            Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
                if (expanded) {
                    Column(Modifier.weight(.44f).verticalScroll(rememberScrollState()).padding(bottom = 20.dp)) { controls() }
                }
                if (expanded && !statement) {
                    Box(Modifier.weight(.56f)) { details() }
                } else {
                    LazyColumn(Modifier.weight(.56f), contentPadding = PaddingValues(bottom = 24.dp)) {
                        if (!expanded) item { controls() }
                        if (statement) {
                            if (groups.isEmpty()) item { Text("Nenhum lançamento neste mês.", Modifier.padding(vertical = 24.dp)) }
                            groups.forEach { (day, spends) ->
                                item {
                                    Row(Modifier.padding(vertical = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Column(Modifier.weight(1f)) {
                                            Text(
                                                month.date.atDay(day).format(dayFormat).replaceFirstChar { it.titlecase(portuguese) },
                                                style = MaterialTheme.typography.titleMedium,
                                            )
                                            Text(
                                                if (spends.size == 1) "1 lançamento" else "${spends.size} lançamentos",
                                                style = MaterialTheme.typography.bodySmall,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            )
                                        }
                                        val costs = spends.mapNotNull { month.cost(it) }
                                        val total = costs.sum()
                                        Text(
                                            when {
                                                costs.size != spends.size -> "Sem cotação"
                                                total < 0 -> signed(-total, month.main)
                                                else -> money(total, month.main)
                                            },
                                            style = MaterialTheme.typography.labelLarge,
                                        )
                                    }
                                }
                                transactions(month, spends, { editing = it.id }, ::remove)
                            }
                        }
                    }
                }
            }
        }
        if (!sheet) SnackbarHost(snacks, Modifier.align(Alignment.BottomCenter))
    }
    if (sheet) {
        ModalBottomSheet(
            onDismissRequest = { viewing = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        ) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
                details()
                SnackbarHost(snacks, Modifier.align(Alignment.BottomCenter))
            }
        }
    }
    editing?.let { id ->
        val spend = month.spends.find { it.id == id }
        if (spend != null || id.isEmpty() && offered.isNotEmpty() && (open == null || selected < open)) {
            SpendEditor(
                spend, currency, offered,
                onSave = { code, amount, note ->
                    val updated = spend?.copy(amount = amount.value, expression = amount.expression, note = note)
                        ?: Spend(selected, amount.value, note, code, amount.expression)
                    onChange(month.put(updated))
                },
                onDelete = {
                    if (spend != null) remove(spend)
                    editing = null
                },
                onDismiss = { editing = null },
                onCurrencyPicked = { currency = it },
                repeatEntry = spend == null,
            )
        } else {
            LaunchedEffect(id) { editing = null }
        }
    }
}

private fun signed(value: Double, currency: String) =
    (if (value < 0) "−" else "+") + money(abs(value), currency)

@Composable
private fun DaySummary(month: Month, day: DayResult, open: Int?, entries: List<Spend>) {
    Text(
        month.date.atDay(day.day).format(dayFormat).replaceFirstChar { it.titlecase(portuguese) },
        Modifier.padding(bottom = 12.dp), style = MaterialTheme.typography.titleLarge,
    )
    if (open != null && day.day > open) {
        if (entries.isNotEmpty()) return
        Text(
            if (day.budget == null) "Ainda não há previsão para este dia."
            else "Se o dia aberto fechasse agora, este dia teria ${money(day.budget, month.main)}.",
            Modifier.padding(bottom = 16.dp),
        )
        return
    }
    val income = entries.filter { it.income }.sumOf { -(month.cost(it) ?: 0.0) }
    val rows = buildList {
        add("Valor do dia" to money(day.budget, month.main))
        add("Gastos" to money(day.spent + income, month.main))
        if (income > 0) add("Entradas" to money(income, month.main))
        if (day.day == open) add("Restam" to money(day.result, month.main))
        else add("Resultado" to (day.result?.let { signed(it, month.main) } ?: "—"))
    }
    Surface(
        modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
        shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer,
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            rows.forEachIndexed { index, (label, value) ->
                if (index == rows.lastIndex) HorizontalDivider()
                Row {
                    Text(label, Modifier.weight(1f))
                    Text(value, style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
}

private fun LazyListScope.transactions(
    month: Month,
    spends: List<Spend>,
    onEdit: (Spend) -> Unit,
    onRemove: (Spend) -> Unit,
) {
    items(spends, key = { it.id }) { spend ->
        val colors = MaterialTheme.colorScheme
        SwipeToDismissBox(
            state = rememberSwipeToDismissBoxState(),
            modifier = Modifier.padding(bottom = 3.dp).clip(RoundedCornerShape(16.dp)),
            enableDismissFromStartToEnd = false,
            onDismiss = { onRemove(spend) },
            backgroundContent = {
                Box(
                    Modifier.fillMaxSize().background(colors.errorContainer).padding(end = 20.dp),
                    contentAlignment = Alignment.CenterEnd,
                ) { Icon(Icons.Rounded.Delete, "Apagar lançamento", tint = colors.onErrorContainer) }
            },
        ) {
            ListItem(
                headlineContent = { Text(spend.note.ifBlank { if (spend.income) "Entrada" else "Gasto" }) },
                trailingContent = {
                    Column(horizontalAlignment = Alignment.End) {
                        Text(
                            if (spend.income) signed(-spend.amount, spend.currency) else money(spend.amount, spend.currency),
                            color = if (spend.income) colors.tertiary else colors.onSurface,
                        )
                        if (spend.currency != month.main) {
                            Text(month.cost(spend)?.let { "≈ " + money(abs(it), month.main) } ?: "Sem cotação")
                        }
                    }
                },
                modifier = Modifier.clickable { onEdit(spend) },
                colors = ListItemDefaults.colors(containerColor = colors.surfaceContainer),
            )
        }
    }
}

@Composable
private fun Calendar(
    month: Month,
    days: List<DayResult>,
    open: Int?,
    selected: Int?,
    onSelect: (Int) -> Unit,
) {
    val offset = month.date.atDay(1).dayOfWeek.value - 1
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val font = LocalDensity.current.fontScale
        if (font > 1.4f || maxWidth < 264.dp) {
            Column {
                for (day in days) {
                    val state = when {
                        open == day.day -> "Restam"
                        open != null && day.day > open -> "Previsão"
                        else -> "Resultado"
                    }
                    ListItem(
                        headlineContent = { Text(month.date.atDay(day.day).format(dayFormat)) },
                        supportingContent = { Text("$state · ${money(day.result, month.main)}") },
                        modifier = Modifier.selectable(selected == day.day, role = Role.Button) { onSelect(day.day) },
                        colors = ListItemDefaults.colors(
                            containerColor = if (selected == day.day) colors.surfaceContainerHigh else colors.surface,
                        ),
                    )
                }
            }
            return@BoxWithConstraints
        }
        val showValue = maxWidth / 7 >= (38 * font).dp
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row {
                listOf("Seg", "Ter", "Qua", "Qui", "Sex", "Sáb", "Dom").forEach {
                    Text(
                        it,
                        Modifier.weight(1f), textAlign = TextAlign.Center, style = MaterialTheme.typography.labelMedium,
                    )
                }
            }
            for (start in (1 - offset)..days.size step 7) {
                Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    for (n in start..start + 6) {
                        val day = days.getOrNull(n - 1)
                        if (day == null) {
                            Spacer(Modifier.weight(1f))
                            continue
                        }
                        val upcoming = open != null && n > open
                        val result = day.result
                        val chosen = n == selected
                        val label = when {
                            upcoming -> "Previsão"
                            n == open -> "Dia aberto, restam"
                            else -> "Dia fechado, resultado"
                        }
                        val date = month.date.atDay(n).format(dayFormat)
                        val tint = when {
                            chosen -> colors.onPrimary
                            upcoming -> colors.onSurfaceVariant
                            result != null && result < 0 -> colors.error
                            else -> colors.onSurface
                        }
                        Surface(
                            modifier = Modifier.weight(1f)
                                .clip(RoundedCornerShape(12.dp))
                                .selectable(chosen, role = Role.Button) { onSelect(n) }
                                .semantics {
                                    contentDescription = if (result == null) "$date. Sem cotação para calcular."
                                        else "$date. $label ${money(result, month.main)}"
                                },
                            color = if (chosen) colors.primary else colors.surfaceContainer,
                            border = if (n == open) BorderStroke(2.dp, colors.tertiary) else null,
                            shape = RoundedCornerShape(12.dp),
                        ) {
                            Column(
                                Modifier.heightIn(min = 62.dp).padding(vertical = 6.dp, horizontal = 2.dp),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text(n.toString(), style = MaterialTheme.typography.labelLarge, color = tint)
                                if (upcoming && result != null && showValue) {
                                    Text(
                                        result.roundToLong().toString(), color = tint,
                                        style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (result != null && !upcoming) {
                                    val sign = if (result < 0) "−" else if (n == open) "" else "+"
                                    if (showValue) Text(
                                        sign + abs(result).roundToLong(), color = tint,
                                        style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    )
                                    if (day.budget != null && day.budget != 0.0) {
                                        val fraction = abs(result / day.budget).coerceIn(0.0, 1.0).toFloat()
                                        Box(
                                            Modifier.fillMaxWidth(.8f).height(4.dp).background(tint.copy(alpha = .15f), CircleShape),
                                            contentAlignment = if (result < 0) Alignment.CenterEnd else Alignment.CenterStart,
                                        ) {
                                            Spacer(Modifier.fillMaxHeight().fillMaxWidth(fraction).background(tint, CircleShape))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
