package app.maimoni.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.TextStyle
import java.util.Currency
import kotlin.math.roundToInt

internal val YearMonth.name: String
    get() = month.getDisplayName(TextStyle.FULL, portuguese).replaceFirstChar { it.titlecase(portuguese) }

@Composable
fun Planning(
    budget: Budget,
    template: Boolean,
    expanded: Boolean,
    onChange: (Budget) -> Unit,
    onSettings: () -> Unit,
    onRefreshRates: (String) -> Unit = {},
) {
    var selected by rememberSaveable(template) { mutableStateOf<YearMonth?>(null) }
    var creating by rememberSaveable { mutableStateOf(false) }
    var requested by rememberSaveable { mutableStateOf<YearMonth?>(null) }
    var help by rememberSaveable { mutableStateOf(false) }
    val month = budget.months.find { it.date == selected }
    var deleting by rememberSaveable(month?.id) { mutableStateOf(false) }
    LaunchedEffect(requested, budget.months) {
        if (requested != null && budget.months.any { it.date == requested }) {
            selected = requested
            creating = false
            requested = null
        }
    }
    BackHandler(enabled = month != null) { selected = null }

    Column(Modifier.fillMaxSize()) {
        Heading(
            title = if (template) "Template" else month?.date?.name ?: "Meses",
            subtitle = month?.date?.year?.toString(),
            onBack = if (month != null) ({ selected = null }) else null,
        ) {
            if (month != null) {
                IconButton(onClick = { deleting = true }) {
                    Icon(Icons.Rounded.Delete, "Excluir mês")
                }
            } else {
                if (template) IconButton(onClick = { help = true }) {
                    Icon(Icons.Rounded.Info, "Como funciona o template")
                }
                IconButton(onClick = onSettings) { Icon(Icons.Rounded.Tune, "Ajustes") }
            }
        }
        if (budget.offered.isEmpty()) {
            TextButton(onClick = onSettings, modifier = Modifier.padding(horizontal = 16.dp)) {
                Text("Ative uma moeda nos ajustes para fazer lançamentos.", color = MaterialTheme.colorScheme.tertiary)
            }
        }
        if (!template && month == null) {
            MonthList(budget.months, expanded, { selected = it }, {
                if (budget.offered.isEmpty()) onSettings() else creating = true
            })
        } else {
            val plan = month ?: Month(
                YearMonth.now().plusMonths(1), budget.template,
                main = budget.main, rates = budget.liveRates[budget.main].orEmpty(),
            )
            key(plan.date, template) {
                Plan(
                    plan, template, expanded, budget.offered,
                    onSave = { onChange(if (template) budget.put(it) else budget.put(plan.put(it))) },
                    onPromote = { onChange(budget.promote(plan, it)) },
                    onRemove = { onChange(if (template) budget.remove(it) else budget.put(plan.remove(it))) },
                    onMove = { item, index -> onChange(budget.move(item, index)) },
                    info = budget.rateInfo[plan.main],
                    onRefresh = { onRefreshRates(plan.main) },
                    onLock = { code, rate -> onChange(budget.put(plan.lockRate(code, rate))) },
                    onNote = { onChange(budget.put(plan.copy(note = it))) },
                )
            }
        }
    }
    if (help) {
        AlertDialog(
            onDismissRequest = { help = false },
            title = { Text("Como funciona o template") },
            text = {
                Text("Novos meses podem começar com estas entradas e saídas. Alterações aqui preservam os meses já criados.\n\nValores variáveis entram como estimativas para você confirmar a cada mês. Itens sem valor contam como zero até você preenchê-los.")
            },
            confirmButton = {
                TextButton(onClick = { help = false }) { Text("Entendi", color = MaterialTheme.colorScheme.tertiary) }
            },
        )
    }
    if (creating) {
        MonthPicker(budget, onDismiss = {
            creating = false
            requested = null
        }) { target ->
            requested = target.date
            if (target !in budget.months) onChange(budget.put(target))
        }
    }
    if (deleting && month != null) {
        ConfirmRemoval(
            "${month.date.name} ${month.date.year}", { deleting = false },
            "Os itens, os gastos e as anotações deste mês serão excluídos. O template será mantido.",
        ) {
            deleting = false
            onChange(budget.copy(months = budget.months - month))
        }
    }
}

@Composable
private fun MonthList(
    months: List<Month>,
    expanded: Boolean,
    onOpen: (YearMonth) -> Unit,
    onCreate: () -> Unit,
) {
    val today = YearMonth.now()
    val current = months.find { it.date == today }
    Box(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
            LazyColumn(Modifier.weight(.44f), contentPadding = PaddingValues(bottom = 96.dp)) {
                if (months.isEmpty()) item { Text("Crie o primeiro mês a partir do template.") }
                months.sortedByDescending { it.date }.groupBy { it.date.year }.forEach { (year, entries) ->
                    item { SectionTitle(year.toString()) }
                    items(entries, key = { it.date.toString() }) { month ->
                        val date = month.date
                        Surface(
                            onClick = { onOpen(date) },
                            modifier = Modifier.fillMaxWidth().padding(bottom = 3.dp),
                            shape = RoundedCornerShape(18.dp),
                            color = MaterialTheme.colorScheme.surfaceContainer,
                        ) {
                            Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(date.name)
                                    if (date == today) Text("Atual", color = MaterialTheme.colorScheme.tertiary)
                                }
                                Text(money(month.summary().net, month.main))
                                Icon(Icons.Rounded.ChevronRight, null)
                            }
                        }
                    }
                }
            }
            if (expanded && current != null) {
                Column(
                    Modifier.weight(.56f).verticalScroll(rememberScrollState()).padding(bottom = 96.dp),
                ) {
                    SectionTitle("${today.name} ${today.year}")
                    Overview(current, false)
                    OutlinedButton(onClick = { onOpen(today) }, modifier = Modifier.padding(top = 16.dp)) {
                        Text("Abrir ${today.name.lowercase(portuguese)}", color = MaterialTheme.colorScheme.tertiary)
                    }
                }
            }
        }
        AddButton("Novo mês", onCreate)
    }
}

@Composable
private fun BoxScope.AddButton(label: String, onClick: () -> Unit) {
    ExtendedFloatingActionButton(
        onClick = onClick,
        modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp).semantics { contentDescription = label },
        containerColor = MaterialTheme.colorScheme.primary,
        contentColor = MaterialTheme.colorScheme.onPrimary,
        icon = { Icon(Icons.Rounded.Add, null) },
        text = { Text(label) },
    )
}

@Composable
private fun SectionTitle(label: String) {
    Text(label, Modifier.padding(top = 18.dp, bottom = 10.dp), style = MaterialTheme.typography.titleLarge)
}

@Composable
private fun Overview(
    month: Month,
    template: Boolean,
    summary: Summary = month.summary(),
    sections: List<String> = summary.totals.keys.toList(),
) {
    val date = month.date
    val today = LocalDate.now()
    val past = summary.activeDay == null
    val headline = if (past) summary.net else summary.amount
    val colors = MaterialTheme.colorScheme
    Surface(shape = RoundedCornerShape(26.dp), color = colors.surfaceContainer) {
        Column(Modifier.fillMaxWidth().padding(20.dp)) {
            Text(when {
                template -> "Previsão por dia em ${date.lengthOfMonth()} dias"
                past -> "Líquido final"
                else -> "Por dia"
            })
            Text(
                money(headline, month.main),
                style = MaterialTheme.typography.displaySmall,
                fontWeight = FontWeight.Medium,
                color = if (headline != null && headline < 0) colors.error else colors.onSurface,
            )
            if (summary.net == null) {
                Text("Falta a cotação de uma das moedas.", color = colors.onSurfaceVariant)
            } else if (summary.amount != null) {
                val rates = month.effectiveRates
                for (code in sections - month.main) {
                    val rate = rates[code] ?: continue
                    Text("≈ ${money(summary.amount * rate, code)} por dia", color = colors.onSurfaceVariant)
                }
            }
            if (!template && !past) {
                Text(
                    when {
                        date > YearMonth.from(today) -> "Mês futuro · ${summary.days} dias"
                        summary.days == 1 -> "Último dia"
                        else -> "${summary.days} dias restantes"
                    },
                    color = colors.onSurfaceVariant,
                )
                Row(
                    Modifier.fillMaxWidth().padding(top = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    verticalAlignment = Alignment.Bottom,
                ) {
                    for (n in 1..date.lengthOfMonth()) {
                        val day = date.atDay(n)
                        val color = when {
                            day == today -> colors.primary
                            day < today -> colors.onSurfaceVariant
                            else -> colors.outlineVariant
                        }
                        val height = when {
                            day == today -> 36.dp
                            day.dayOfWeek.value >= 6 -> 14.dp
                            else -> 26.dp
                        }
                        Spacer(Modifier.weight(1f).height(height).background(color, CircleShape))
                    }
                }
            }
        }
    }
    if (template) {
        Text(
            "Os itens entram nos novos meses. Os meses já criados continuam iguais.",
            Modifier.padding(top = 12.dp), color = colors.onSurfaceVariant,
        )
    }
    SectionTitle("Resumo do mês")
    Surface(shape = RoundedCornerShape(22.dp), color = colors.surfaceContainer) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
            val rates = month.effectiveRates
            val others = sections - month.main
            (others + month.main).forEach { code ->
                val total = summary.totals[code]
                if (others.isNotEmpty()) {
                    Text(code, Modifier.padding(top = 12.dp), color = colors.tertiary)
                }
                val figures = buildList {
                    add("Entradas" to money(total?.income ?: 0.0, code))
                    add("Saídas" to money(total?.expenses ?: 0.0, code))
                    if (code != month.main) {
                        add("Saldo em $code" to money(total?.net ?: 0.0, code))
                        if (total != null) {
                            val rate = rates[code]
                            val label = when {
                                rate == null -> "Sem cotação"
                                code in month.lockedRates -> "÷ ${formatRate(rate)} · Travada"
                                else -> "÷ ${formatRate(rate)}"
                            }
                            add(label to money(total.converted, month.main))
                        }
                    } else {
                        if (others.isNotEmpty()) add("Convertido" to money(summary.converted, code))
                        add("Livre no mês" to money(summary.net, code))
                    }
                }
                figures.forEachIndexed { index, (label, value) ->
                    if (index > 0) HorizontalDivider()
                    Row(Modifier.padding(vertical = 12.dp)) {
                        Text(label, Modifier.weight(1f))
                        Text(value, fontWeight = FontWeight.Medium)
                    }
                }
            }
        }
    }
}

@Composable
private fun Plan(
    plan: Month,
    template: Boolean,
    expanded: Boolean,
    offered: List<String>,
    onSave: (Item) -> Unit,
    onPromote: (Item) -> Unit,
    onRemove: (String) -> Unit,
    onMove: (Item, Int) -> Unit,
    info: RateInfo?,
    onRefresh: () -> Unit,
    onLock: (String, Double?) -> Unit,
    onNote: (String) -> Unit,
) {
    var overview by rememberSaveable { mutableStateOf(!template && !expanded) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var addingIn by rememberSaveable { mutableStateOf<String?>(null) }
    val summary = plan.summary()
    val groups = plan.items.groupBy { it.currency }
    val sections = (offered + if (template) groups.keys else summary.totals.keys).distinct().sorted()
    Box(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
            if (expanded) {
                Column(Modifier.weight(.44f).verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
                    Overview(plan, template, summary, sections)
                }
            }
            Column(Modifier.weight(.56f)) {
                if (!template) {
                    val pending = summary.totals.values.sumOf { it.unresolved }
                    val label = if (pending > 0) "Itens ($pending)" else "Itens"
                    Choices(listOf("Resumo", label), if (overview) 0 else 1) { overview = it == 0 }
                }
                val overviewState = rememberLazyListState()
                val itemsState = rememberLazyListState()
                LazyColumn(
                    state = if (overview) overviewState else itemsState,
                    contentPadding = PaddingValues(top = 12.dp, bottom = if (overview) 24.dp else 96.dp),
                ) {
                    if (!expanded && (overview || template)) item { Overview(plan, template, summary, sections) }
                    if (overview) {
                        item {
                            Rates(plan, sections, info, onRefresh, onLock)
                            SectionTitle("Anotações")
                            // The server trims notes. Keep whitespace while typing through a sync.
                            var draft by rememberSaveable(plan.id) { mutableStateOf(plan.note) }
                            OutlinedTextField(
                                value = draft.takeIf { it.trim() == plan.note.trim() } ?: plan.note,
                                onValueChange = {
                                    draft = it.take(2000)
                                    onNote(draft.trim())
                                },
                                modifier = Modifier.fillMaxWidth(),
                                placeholder = { Text("Algo para lembrar deste mês") }, minLines = 3, maxLines = 12,
                                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                            )
                        }
                    } else {
                        if (template && sections.size > 1) item {
                            TextButton(onClick = onRefresh) {
                                Icon(Icons.Rounded.Refresh, null, tint = MaterialTheme.colorScheme.tertiary)
                                Text("Atualizar cotações", color = MaterialTheme.colorScheme.tertiary)
                            }
                        }
                        sections.forEach { currency ->
                            val entries = groups[currency].orEmpty()
                            val totals = summary.totals[currency]
                            item {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Box(Modifier.weight(1f)) {
                                        SectionTitle(if (sections.size == 1) "Entradas e saídas" else currency)
                                    }
                                    val unresolved = totals?.unresolved ?: 0
                                    if (!template && unresolved > 0) {
                                        Text("$unresolved a confirmar", color = MaterialTheme.colorScheme.tertiary)
                                    }
                                    if (sections.size > 1 && currency in offered) {
                                        IconButton(onClick = {
                                            addingIn = currency
                                            editing = ""
                                        }) {
                                            Icon(Icons.Rounded.Add, "Novo item em $currency")
                                        }
                                    }
                                }
                                if (entries.isEmpty()) Text("Nenhum item em $currency", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            for (income in listOf(true, false)) {
                                val group = entries.filter { it.income == income }
                                if (group.isEmpty()) continue
                                item {
                                    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), Arrangement.SpaceBetween) {
                                        Text(if (income) "Entradas" else "Saídas")
                                        Text(money(if (income) totals?.income else totals?.expenses, currency))
                                    }
                                }
                                itemsIndexed(group, key = { _, item -> item.id }) { index, item ->
                                    ItemRow(
                                        item, template, index, group.size,
                                        onEdit = { editing = item.id },
                                        onPaid = { onSave(item.copy(paid = it)) },
                                        onMove = { onMove(item, it) },
                                    )
                                }
                            }
                            if (!template && totals != null && entries.any { !it.income }) item {
                                if (totals.expenses > 0) {
                                    LinearProgressIndicator(
                                        progress = { (totals.paid / totals.expenses).toFloat().coerceIn(0f, 1f) },
                                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                                        trackColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                                    )
                                }
                                Row {
                                    Text("Pago\n${money(totals.paid, currency)}", Modifier.weight(1f))
                                    Text("Falta pagar\n${money(totals.pending, currency)}", Modifier.weight(1f), textAlign = TextAlign.End)
                                }
                            }
                        }
                    }
                }
            }
        }
        if (!overview && offered.isNotEmpty()) AddButton("Novo item") {
            addingIn = plan.main.takeIf { it in offered }
            editing = ""
        }
    }
    editing?.let { id ->
        val entry = plan.items.find { it.id == id }
        if (id.isNotEmpty() && entry == null) {
            LaunchedEffect(id) { editing = null }
            return@let
        }
        ItemEditor(
            item = entry,
            initialCurrency = addingIn,
            template = template,
            currencies = offered,
            onDismiss = { editing = null },
            onSave = {
                onSave(it)
                editing = null
            },
            onPromote = {
                onPromote(it)
                editing = null
            },
            onRemove = {
                onRemove(it)
                editing = null
            },
        )
    }
}

@Composable
private fun ItemRow(
    item: Item,
    template: Boolean,
    index: Int,
    count: Int,
    onEdit: () -> Unit,
    onPaid: (Boolean) -> Unit,
    onMove: (Int) -> Unit,
) {
    var rowHeight by remember { mutableIntStateOf(1) }
    var drag by remember { mutableFloatStateOf(0f) }
    val subtitle = when {
        template -> if (item.variable) "Valor variável" else "Valor fixo"
        item.amount == null -> "Falta o valor"
        item.needsReview -> "Confirmar estimativa"
        item.income -> if (item.paid) "Recebido" else "A receber"
        else -> if (item.paid) "Pago" else "A pagar"
    }
    Surface(
        onClick = onEdit,
        modifier = Modifier.fillMaxWidth().padding(bottom = 3.dp)
            .zIndex(if (drag == 0f) 0f else 1f)
            .graphicsLayer { translationY = drag },
        shadowElevation = if (drag == 0f) 0.dp else 8.dp,
        shape = RoundedCornerShape(18.dp), color = MaterialTheme.colorScheme.surfaceContainer,
    ) {
        Row(
            Modifier.onSizeChanged { rowHeight = it.height }.padding(horizontal = 8.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (template) {
                Icon(
                    if (item.income) Icons.Rounded.SouthWest else Icons.Rounded.NorthEast,
                    if (item.income) "Entrada" else "Saída", Modifier.padding(10.dp),
                )
            } else {
                Checkbox(
                    checked = item.paid,
                    onCheckedChange = onPaid,
                    modifier = Modifier.semantics {
                        contentDescription = (if (item.income) "Recebido" else "Pago") + " • " + item.name
                    },
                )
            }
            Column(Modifier.weight(1f).padding(end = 8.dp)) {
                Text(
                    item.name, style = MaterialTheme.typography.titleMedium,
                    textDecoration = if (item.paid && !template) TextDecoration.LineThrough else null,
                )
                Text(
                    subtitle, style = MaterialTheme.typography.bodySmall,
                    color = if (!template && (item.needsReview || item.amount == null)) MaterialTheme.colorScheme.tertiary
                        else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (item.expression != null) Icon(Icons.Rounded.Functions, "Valor calculado", Modifier.size(18.dp))
            Text(money(item.amount, item.currency))
            if (template && count > 1) {
                ReorderHandle(item, index, count, rowHeight, onMove) { drag = it }
            } else {
                Icon(Icons.Rounded.ChevronRight, null)
            }
        }
    }
}

@Composable
private fun ReorderHandle(
    item: Item,
    index: Int,
    count: Int,
    height: Int,
    onMove: (Int) -> Unit,
    onDrag: (Float) -> Unit,
) {
    val move by rememberUpdatedState(onMove)
    Icon(
        Icons.Rounded.DragHandle, "Reordenar ${item.name}",
        Modifier.size(48.dp)
            .semantics {
                customActions = buildList {
                    if (index > 0) add(CustomAccessibilityAction("Mover para cima") {
                        onMove(index - 1)
                        true
                    })
                    if (index < count - 1) add(CustomAccessibilityAction("Mover para baixo") {
                        onMove(index + 1)
                        true
                    })
                }
            }
            .pointerInput(item.id, index, count, height) {
                var drag = 0f
                val size = height + 3.dp.toPx()
                detectVerticalDragGestures(
                    onDragStart = { drag = 0f },
                    onDragEnd = {
                        val to = index + (drag / size).roundToInt()
                        onDrag(0f)
                        if (to != index) move(to)
                    },
                    onDragCancel = { onDrag(0f) },
                ) { change, delta ->
                    change.consume()
                    drag = (drag + delta).coerceIn(-index * size, (count - 1 - index) * size)
                    onDrag(drag)
                }
            }.padding(12.dp),
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun Rates(plan: Month, sections: List<String>, info: RateInfo?, onRefresh: () -> Unit, onLock: (String, Double?) -> Unit) {
    val currencies = (sections + plan.lockedRates.keys).distinct() - plan.main
    if (currencies.isEmpty()) return
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val rates = plan.effectiveRates
    Row(verticalAlignment = Alignment.CenterVertically) {
        SectionTitle("Cotações")
        Spacer(Modifier.weight(1f))
        IconButton(onClick = onRefresh) { Icon(Icons.Rounded.Refresh, "Atualizar cotações") }
    }
    Text("Quanto vale ${money(1.0, plan.main)}", style = MaterialTheme.typography.bodyMedium)
    val status = if (info?.fresh(java.time.Instant.now()) == true) "Ao vivo" else "Última cotação salva"
    if (info != null) {
        val date = info.fetchedAt.atZone(java.time.ZoneId.systemDefault())
            .format(java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm"))
        val source = when (info.source) {
            "frankfurter" -> "Frankfurter (BCE)"
            "open-er-api" -> "Open ER API"
            else -> "Cache"
        }
        Text("$source · $date", style = MaterialTheme.typography.bodySmall)
    }
    for (code in currencies) {
        val rate = rates[code]
        val locked = code in plan.lockedRates
        val live = plan.rates[code]
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(if (rate != null) "${formatRate(rate)} $code" else code)
                Text(
                    when {
                        rate == null -> "Sem cotação agora"
                        locked && live != null -> "Travada · $status ${formatRate(live)}"
                        locked -> "Travada"
                        else -> status
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            IconButton(onClick = { selected = code }) { Icon(Icons.Rounded.Edit, "Definir cotação de $code") }
            IconButton(
                onClick = { onLock(code, if (locked) null else rate) },
                enabled = rate != null,
            ) {
                if (locked) Icon(Icons.Rounded.Lock, "Usar cotação ao vivo de $code")
                else Icon(Icons.Rounded.LockOpen, "Travar cotação de $code")
            }
        }
    }
    selected?.let { code ->
        var text by rememberSaveable(code) { mutableStateOf(rates[code]?.toString()?.replace('.', ',').orEmpty()) }
        val value = text.replace(',', '.').toDoubleOrNull()?.takeIf { it > 0 && it.isFinite() }
        AlertDialog(
            onDismissRequest = { selected = null },
            title = { Text("Travar cotação") },
            text = {
                OutlinedTextField(
                    value = text, onValueChange = { text = it },
                    label = { Text("1 ${plan.main} em $code") }, singleLine = true,
                )
            },
            confirmButton = {
                Button(
                    enabled = value != null,
                    onClick = {
                        onLock(code, value)
                        selected = null
                    },
                ) { Text("Travar") }
            },
            dismissButton = {
                TextButton(onClick = { selected = null }) {
                    Text("Cancelar", color = MaterialTheme.colorScheme.tertiary)
                }
            },
        )
    }
}

@Composable
internal fun CurrencyChoice(currencies: List<String>, code: String, onSelect: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        FilledTonalButton(
            onClick = {
                if (currencies.size == 2) onSelect(currencies.first { it != code })
                else expanded = true
            },
            modifier = Modifier.heightIn(min = 52.dp),
            shape = RoundedCornerShape(16.dp),
            colors = ButtonDefaults.filledTonalButtonColors(
                containerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                contentColor = MaterialTheme.colorScheme.onSurface,
            ),
            contentPadding = PaddingValues(horizontal = 14.dp),
            enabled = currencies.size > 1,
        ) {
            Text(code)
            if (currencies.size > 1) {
                Icon(
                    if (currencies.size == 2) Icons.Rounded.SwapHoriz else Icons.Rounded.ExpandMore,
                    "Trocar moeda", Modifier.padding(start = 6.dp).size(18.dp),
                )
            }
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            currencies.forEach { currency ->
                DropdownMenuItem(
                    text = { Text("$currency · ${Currency.getInstance(currency).getDisplayName(portuguese)}") },
                    onClick = {
                        onSelect(currency)
                        expanded = false
                    },
                )
            }
        }
    }
}

@Composable
internal fun Choices(labels: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    val colors = MaterialTheme.colorScheme
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        labels.forEachIndexed { index, label ->
            SegmentedButton(
                selected = index == selected,
                onClick = { onSelect(index) },
                shape = SegmentedButtonDefaults.itemShape(index, labels.size),
                colors = SegmentedButtonDefaults.colors(
                    activeContainerColor = colors.primary,
                    activeContentColor = colors.onPrimary,
                ),
            ) { Text(label) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlanSheet(title: String, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(
            Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(title, style = MaterialTheme.typography.headlineSmall)
            content()
        }
    }
}

@Composable
internal fun MonthPicker(
    budget: Budget,
    onDismiss: () -> Unit,
    initial: YearMonth? = null,
    onOpen: (Month) -> Unit,
) {
    var date by rememberSaveable {
        mutableStateOf(initial ?: generateSequence(YearMonth.now()) { it.plusMonths(1) }.first { candidate ->
            budget.months.none { it.date == candidate }
        })
    }
    var main by rememberSaveable(budget.offered) { mutableStateOf(budget.main) }
    var pickingMonth by remember { mutableStateOf(false) }
    var year by rememberSaveable(date.year) { mutableStateOf(date.year.toString()) }
    val validYear = (year.toIntOrNull() ?: 0) in 2000..2100
    val existing = budget.months.find { it.date == date }
    PlanSheet("Novo mês", onDismiss) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { date = date.minusMonths(1) }, enabled = date > YearMonth.of(2000, 1)) {
                Icon(Icons.Rounded.ChevronLeft, "Mês anterior")
            }
            BoxWithConstraints(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                val label = if (maxWidth < 136.dp) date.name.take(3) else date.name
                TextButton(onClick = { pickingMonth = true }, contentPadding = PaddingValues(0.dp)) {
                    Text(label, color = MaterialTheme.colorScheme.tertiary, modifier = Modifier.semantics {
                        contentDescription = date.name
                    })
                    Icon(Icons.Rounded.ExpandMore, "Escolher mês", tint = MaterialTheme.colorScheme.tertiary)
                }
                DropdownMenu(expanded = pickingMonth, onDismissRequest = { pickingMonth = false }) {
                    for (number in 1..12) {
                        val target = date.withMonth(number)
                        DropdownMenuItem(
                            text = { Text(target.name) },
                            onClick = {
                                date = target
                                pickingMonth = false
                            },
                        )
                    }
                }
            }
            OutlinedTextField(
                value = year, onValueChange = { input ->
                    year = input.filter { it.isDigit() }.take(4)
                    year.toIntOrNull()?.takeIf { it in 2000..2100 }?.let { date = date.withYear(it) }
                },
                label = { Text("Ano") }, singleLine = true,
                modifier = Modifier.width(88.dp), isError = !validYear,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
            )
            IconButton(onClick = { date = date.plusMonths(1) }, enabled = date < YearMonth.of(2100, 12)) {
                Icon(Icons.Rounded.ChevronRight, "Mês seguinte")
            }
        }
        if (!validYear) {
            Text("Informe um ano de 2000 a 2100.", color = MaterialTheme.colorScheme.error)
        } else if (existing != null) {
            Text("Este mês já existe.")
            Button(onClick = { onOpen(existing) }, modifier = Modifier.fillMaxWidth()) { Text("Abrir") }
        } else if (budget.offered.isEmpty()) {
            Text("Ative uma moeda nos ajustes antes de criar o mês.")
        } else {
            if (budget.offered.size > 1) {
                Text("Os saldos e o valor do dia serão calculados nesta moeda.")
                CurrencyChoice(budget.offered, main) { main = it }
            }
            Text("O template traz os valores fixos e as estimativas para confirmar.")
            Button(onClick = { onOpen(budget.newMonth(date, true, main)) }, modifier = Modifier.fillMaxWidth()) {
                Text("Criar do template")
            }
            val previous = budget.months.filter { it.date < date }.maxByOrNull { it.date }
            Text(if (previous == null) "Ainda não há um mês anterior para copiar."
                else "Copie os itens de ${previous.date.name.lowercase(portuguese)} de ${previous.date.year} sem os pagamentos nem os gastos diários.")
            OutlinedButton(
                onClick = { onOpen(budget.newMonth(date, false, main)) },
                enabled = previous != null,
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.tertiary),
            ) { Text("Copiar mês anterior") }
        }
    }
}

@Composable
internal fun ItemEditor(
    item: Item?,
    template: Boolean,
    currencies: List<String>,
    onDismiss: () -> Unit,
    onSave: (Item) -> Unit,
    onRemove: (String) -> Unit,
    onPromote: (Item) -> Unit = {},
    suggestedName: String = "",
    fixedKind: Boolean? = null,
    initialCurrency: String? = null,
) {
    var name by rememberSaveable { mutableStateOf(item?.name ?: suggestedName) }
    val initialAmount = rememberSaveable {
        item?.expression ?: item?.amount?.let { String.format(portuguese, "%.2f", it) }.orEmpty()
    }
    var amount by rememberSaveable { mutableStateOf(initialAmount) }
    var income by rememberSaveable { mutableStateOf(item?.income ?: fixedKind ?: false) }
    var variable by rememberSaveable { mutableStateOf(item?.variable ?: false) }
    var currency by rememberSaveable {
        mutableStateOf(item?.currency ?: initialCurrency?.takeIf { it in currencies } ?: currencies.firstOrNull().orEmpty())
    }
    var deleting by rememberSaveable { mutableStateOf(false) }
    val parsed = parseAmount(amount)
    val changed = item == null || amount.trim() != initialAmount
    val invalid = changed && amount.isNotBlank() && parsed == null
    val valid = name.isNotBlank() && !invalid && (fixedKind == null || amount.isNotBlank()) &&
        (currency in currencies || currency == item?.currency)
    fun draft(): Item {
        val original = item ?: Item(name.trim(), parsed?.value)
        return original.copy(
            name = name.trim(),
            amount = if (changed) parsed?.value else original.amount,
            expression = if (changed) parsed?.expression else original.expression,
            currency = currency, variable = variable, income = income,
            needsReview = !changed && original.needsReview,
        )
    }

    val title = when {
        item != null -> "Editar item"
        fixedKind == true -> "Nova entrada"
        fixedKind == false -> "Nova saída"
        else -> "Novo item"
    }
    PlanSheet(title, onDismiss) {
        val accent = MaterialTheme.colorScheme.tertiary
        val focus = remember { FocusRequester() }
        val focusAmount = item != null || suggestedName.isNotEmpty()
        LaunchedEffect(Unit) { focus.requestFocus() }
        val fieldColors = OutlinedTextFieldDefaults.colors(
            focusedLabelColor = accent, focusedBorderColor = accent, cursorColor = accent,
        )
        if (fixedKind == null) Choices(listOf("Saída", "Entrada"), if (income) 1 else 0) { income = it == 1 }
        OutlinedTextField(
            value = name, onValueChange = { name = it.take(120) }, label = { Text("Nome") },
            modifier = Modifier.fillMaxWidth().then(if (focusAmount) Modifier else Modifier.focusRequester(focus)),
            singleLine = true, colors = fieldColors,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Next),
        )
        OutlinedTextField(
            value = amount, onValueChange = { amount = it }, label = { Text("Valor em $currency") },
            colors = fieldColors,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { if (valid) onSave(draft()) }),
            modifier = Modifier.fillMaxWidth().then(if (focusAmount) Modifier.focusRequester(focus) else Modifier),
            singleLine = true, isError = invalid,
            supportingText = {
                Text(when {
                    invalid -> "Digite um número ou uma conta, como 11,99+2,99."
                    parsed?.expression != null -> money(parsed.value, currency)
                    fixedKind != null -> "Informe o valor por mês."
                    variable && template -> "A estimativa pode ficar em branco."
                    else -> "Aceita contas, como 11,99+2,99."
                })
            },
        )
        if (item == null && currencies.size > 1) CurrencyChoice(currencies, currency) { currency = it }
        if (template && fixedKind == null) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .toggleable(value = variable, role = Role.Switch) { variable = it },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text("Varia a cada mês")
                    Text("O mês novo pede para confirmar a estimativa.", style = MaterialTheme.typography.bodySmall)
                }
                Switch(checked = variable, onCheckedChange = null)
            }
        }
        Button(
            onClick = { onSave(draft()) },
            enabled = valid,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text(if (item == null) "Adicionar" else "Salvar")
        }
        if (item != null) {
            if (!template) {
                if (item.needsReview) OutlinedButton(
                    onClick = { onSave(draft().copy(needsReview = false)) },
                    enabled = valid && amount.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = accent),
                ) { Text("Confirmar valor") }
                // The promotion endpoint copies the persisted month item. Save changes first.
                val unchanged = item == draft()
                OutlinedButton(
                    onClick = { onPromote(item) },
                    enabled = valid && unchanged,
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.tertiary),
                ) {
                    Text(if (item.templateId == null) "Salvar no template" else "Atualizar no template")
                }
                if (!unchanged) Text("Salve as alterações no mês antes de atualizar o template.")
            }
            TextButton(onClick = { deleting = true }, modifier = Modifier.fillMaxWidth()) {
                Text("Excluir item", color = MaterialTheme.colorScheme.error)
            }
        }
    }
    if (deleting && item != null) {
        ConfirmRemoval(
            item.name, { deleting = false },
            if (template) "Os meses já criados mantêm este item." else "O item será removido apenas deste mês.",
        ) { onRemove(item.id) }
    }
}

@Composable
private fun ConfirmRemoval(name: String, onDismiss: () -> Unit, message: String, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Excluir $name?") },
        text = { Text(message) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text("Excluir", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancelar", color = MaterialTheme.colorScheme.tertiary) }
        },
    )
}
