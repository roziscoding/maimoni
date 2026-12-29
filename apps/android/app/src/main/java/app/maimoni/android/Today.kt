package app.maimoni.android

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.ReceiptLong
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalDate
import kotlin.math.abs
import kotlinx.coroutines.launch

@Composable
fun Today(
    month: Month,
    expanded: Boolean,
    onChange: (Month) -> Unit,
    today: LocalDate = LocalDate.now(),
    offered: List<String> = listOf(month.main),
    onRefreshRates: (String) -> Unit = {},
    onSettings: () -> Unit = {},
    openSpend: Boolean = false,
    onSpendOpened: () -> Unit = {},
) {
    val summary = month.summary(today)
    val day = summary.activeDay
    val snacks = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val current by rememberUpdatedState(month)
    val update by rememberUpdatedState(onChange)
    val haptics = LocalHapticFeedback.current
    var editing by rememberSaveable(month.date, day) { mutableStateOf<String?>(null) }
    var closing by rememberSaveable(month.date, day) { mutableStateOf(false) }
    var currency by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(openSpend, day, summary.amount, offered) {
        if (openSpend && day != null && summary.amount != null && offered.isNotEmpty()) {
            editing = ""
            onSpendOpened()
        }
    }

    fun undoable(message: String, undo: (Month) -> Month) {
        scope.launch {
            snacks.currentSnackbarData?.dismiss()
            val result = snacks.showSnackbar(message, "Desfazer", duration = SnackbarDuration.Long)
            if (result == SnackbarResult.ActionPerformed && current.id == month.id) {
                update(undo(current))
            }
        }
    }

    fun remove(spend: Spend) {
        onChange(month.remove(spend.id))
        undoable("Lançamento apagado") {
            it.put(Spend(spend.day, spend.amount, spend.note, spend.currency, spend.expression))
        }
    }

    Box(Modifier.fillMaxSize()) {
        if (day == null || summary.amount == null || summary.remaining == null) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                if (day == null) {
                    Text("Todos os dias do mês foram fechados.")
                    Text("Total gasto: ${money(summary.spentTotal, month.main)}")
                } else {
                    Text("Falta a cotação de uma das moedas do mês.")
                    Button(onClick = { onRefreshRates(month.main) }) { Text("Tentar novamente") }
                }
            }
        } else {
            val spends = month.spends.filter { it.day == day }.sortedBy { it.createdAt }
            val close = { closing = true }
            val add: @Composable () -> Unit = {
                if (offered.isEmpty()) {
                    Button(onClick = onSettings) { Text("Ativar moedas") }
                } else {
                    AddButton { editing = "" }
                }
            }
            BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
                val compact = maxHeight < 565.dp
                val overview: @Composable () -> Unit = {
                    if (day < today.dayOfMonth) {
                        Text(
                            "O dia $day ainda está aberto. Gastos novos entram nele. Feche o dia para distribuir o saldo pelos dias restantes.",
                            Modifier.padding(bottom = 12.dp),
                            color = MaterialTheme.colorScheme.tertiary,
                        )
                    }
                    Balance(month, summary, spends, offered, compact)
                }
                if (expanded) {
                    Row(horizontalArrangement = Arrangement.spacedBy(32.dp)) {
                        Column(Modifier.weight(.44f).verticalScroll(rememberScrollState())) {
                            overview()
                            Calculation(summary, month.main)
                            Spacer(Modifier.height(12.dp))
                            CloseButton(close, Modifier.fillMaxWidth())
                        }
                        Column(Modifier.weight(.56f), horizontalAlignment = Alignment.End) {
                            SpendList(spends, month, { editing = it }, ::remove, Modifier.weight(1f))
                            add()
                            Spacer(Modifier.height(16.dp))
                        }
                    }
                } else {
                    Column {
                        SpendList(spends, month, { editing = it }, ::remove, Modifier.weight(1f), overview, summary)
                        Row(
                            Modifier.fillMaxWidth().padding(vertical = 10.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            CloseButton(close, Modifier.weight(1f, fill = false))
                            Spacer(Modifier.width(8.dp))
                            add()
                        }
                    }
                }
            }
            if (closing) {
                val next = month.close(today)
                val after = next.summary(today)
                AlertDialog(
                    onDismissRequest = { closing = false },
                    title = { Text("Fechar o dia $day?") },
                    text = {
                        val balance = money(abs(summary.remaining), month.main)
                        val impact = if (summary.remaining < 0) "Passou $balance do limite." else "Sobraram $balance."
                        val forecast = when {
                            after.activeDay == null -> "É o último dia do mês."
                            after.days == 1 -> "O último dia do mês terá ${money(after.amount, month.main)}."
                            else -> "A partir do dia ${after.activeDay}, serão ${money(after.amount, month.main)} por dia, por ${after.days} dias."
                        }
                        Text("$impact $forecast")
                    },
                    confirmButton = {
                        Button(onClick = {
                            closing = false
                            onChange(next)
                            haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                            val detail = after.amount?.let { " · ${money(it, month.main)} por dia" }.orEmpty()
                            undoable("Dia $day fechado$detail") { it.copy(activeDay = month.activeDay) }
                        }) { Text("Fechar o dia") }
                    },
                    dismissButton = {
                        TextButton(onClick = { closing = false }) {
                            Text("Cancelar", color = MaterialTheme.colorScheme.tertiary)
                        }
                    },
                )
            }
            editing?.let { id ->
                val spend = spends.find { it.id == id }
                if (spend == null && (id.isNotEmpty() || offered.isEmpty())) {
                    LaunchedEffect(id) { editing = null }
                    return@let
                }
                SpendEditor(
                    spend, currency, offered,
                    onSave = { code, amount, note ->
                        val updated = spend?.copy(amount = amount.value, expression = amount.expression, note = note)
                            ?: Spend(day, amount.value, note, code, amount.expression)
                        onChange(month.put(updated))
                    },
                    onDelete = {
                        editing = null
                        if (spend != null) remove(spend)
                    },
                    onDismiss = { editing = null },
                    onCurrencyPicked = { currency = it },
                )
            }
        }
        SnackbarHost(
            snacks,
            Modifier.align(Alignment.BottomCenter).padding(bottom = if (day == null) 0.dp else 72.dp),
        )
    }
}

@Composable
private fun CloseButton(onClick: () -> Unit, modifier: Modifier) {
    OutlinedButton(
        onClick, modifier.heightIn(min = 48.dp),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
        contentPadding = PaddingValues(horizontal = 12.dp),
    ) {
        Icon(Icons.Rounded.Check, null, Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text("Fechar o dia")
    }
}

@Composable
private fun AddButton(onClick: () -> Unit) {
    ExtendedFloatingActionButton(
        modifier = Modifier.semantics { contentDescription = "Lançar gasto" },
        onClick = onClick,
        containerColor = MaterialTheme.colorScheme.primary,
        icon = { Icon(Icons.Rounded.Add, null) },
        text = { Text("Lançar gasto") },
    )
}

@Composable
private fun Balance(month: Month, summary: Summary, spends: List<Spend>, offered: List<String>, compact: Boolean) {
    val amount = requireNotNull(summary.amount)
    val remaining = requireNotNull(summary.remaining)
    val colors = MaterialTheme.colorScheme
    val available = amount + summary.incomeToday
    val progress by animateFloatAsState(
        if (available > 0) (remaining / available).toFloat().coerceIn(0f, 1f) else 0f,
        label = "Saldo disponível",
    )
    val rates = month.effectiveRates
    val conversions = ((offered + month.otherCurrencies).distinct() - month.main).mapNotNull { code ->
        rates[code]?.let { "≈ ${money(abs(remaining) * it, code)}" }
    }
    val label = money(abs(remaining), month.main)
    val scale = LocalDensity.current.fontScale
    val dial = scale <= 1.3f && label.length <= 12
    Box(
        Modifier.fillMaxWidth().heightIn(min = if (compact) 163.dp else 198.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (dial) {
            Canvas(Modifier.width(if (compact) 207.dp else 250.dp).aspectRatio(260f / 205f)) {
                val unit = size.width / 260f
                val center = Offset(130 * unit, 130 * unit)
                for (i in 0..40) {
                    rotate(-120f + i * 6, center) {
                        drawLine(
                            colors.onSurfaceVariant.copy(alpha = .65f),
                            Offset(center.x, 7 * unit),
                            Offset(center.x, (if (i % 5 == 0) 15 else 11) * unit),
                            strokeWidth = 1.5f * unit,
                        )
                    }
                }
                val topLeft = Offset(26 * unit, 26 * unit)
                val arc = Size(208 * unit, 208 * unit)
                val stroke = Stroke(13 * unit, cap = StrokeCap.Round)
                drawArc(colors.surfaceContainerHighest, 150f, 240f, false, topLeft, arc, style = stroke)
                if (remaining < 0 || progress > 0) {
                    drawArc(
                        if (remaining < 0) colors.error else colors.primary,
                        150f, if (remaining < 0) 240f else 240f * progress,
                        false, topLeft, arc, style = stroke,
                    )
                }
                // Split the used part of the dial into individual expenses, in recording order.
                if (available > 0 && remaining >= 0) {
                    var angle = 390f
                    for (spend in spends) {
                        val cost = month.cost(spend) ?: continue
                        if (cost <= 0) continue
                        angle -= 240f * (cost / available).toFloat()
                        if (angle <= 150f + 240f * progress + 4f) break
                        drawArc(colors.surface, angle - .65f, 1.3f, false, topLeft, arc, style = Stroke(14 * unit))
                    }
                }
            }
        }
        Column(Modifier.padding(top = if (dial) 26.dp else 0.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                if (remaining < 0) "Acima do limite" else "Disponível hoje",
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
            )
            val size = if (!dial) 30f else (if (compact) 255f else 310f) / label.length / scale
            Text(label, fontSize = size.coerceAtMost(42f).sp, fontWeight = FontWeight.Medium, letterSpacing = (-1).sp)
            if (conversions.isNotEmpty()) {
                Text(
                    conversions.first(),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                )
            }
        }
    }
    conversions.drop(1).forEach {
        Text(
            it, Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant, textAlign = TextAlign.Center,
        )
    }
    Row(Modifier.fillMaxWidth().padding(top = 6.dp, bottom = if (compact) 12.dp else 20.dp)) {
        val figures = buildList {
            add("Valor do dia" to amount)
            if (summary.incomeToday > 0) add("Entradas" to summary.incomeToday)
            add("Gasto hoje" to summary.spentToday + summary.incomeToday)
        }
        figures.forEachIndexed { index, (label, value) ->
            if (index > 0) VerticalDivider(Modifier.height(44.dp))
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(label, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                Text(money(value, month.main), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

@Composable
private fun Calculation(summary: Summary, currency: String) {
    Column(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(24.dp))
            .padding(16.dp),
    ) {
        Text("Cálculo do dia", style = MaterialTheme.typography.titleSmall)
        val rows = listOf(
            "Livre no mês" to money(summary.net, currency),
            "Gasto anterior" to money(summary.spentBefore, currency),
            "Dias restantes" to summary.days.toString(),
            "Por dia" to money(summary.amount, currency),
        )
        rows.forEachIndexed { index, (label, value) ->
            if (index > 0) HorizontalDivider()
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                Text(value, style = MaterialTheme.typography.titleSmall)
            }
        }
    }
}

@Composable
private fun SpendList(
    spends: List<Spend>,
    month: Month,
    onEdit: (String) -> Unit,
    onRemove: (Spend) -> Unit,
    modifier: Modifier,
    overview: (@Composable () -> Unit)? = null,
    summary: Summary? = null,
) {
    val colors = MaterialTheme.colorScheme
    LazyColumn(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (overview != null) item { overview() }
        item {
            Row(Modifier.padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (spends.any { it.income }) "Lançamentos do dia" else "Gastos do dia",
                    Modifier.weight(1f), style = MaterialTheme.typography.titleMedium,
                )
                if (spends.isNotEmpty()) {
                    val costs = spends.mapNotNull { month.cost(it) }
                    Text(
                        if (costs.size == spends.size) money(costs.sum(), month.main) else "Sem cotação",
                        style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant,
                    )
                }
            }
        }
        if (spends.isEmpty()) {
            item { Text("Nada lançado ainda.", Modifier.padding(vertical = 12.dp), color = colors.onSurfaceVariant) }
        }
        itemsIndexed(spends, key = { _, spend -> spend.id }) { index, spend ->
            val top = if (index == 0) 22.dp else 5.dp
            val bottom = if (index == spends.lastIndex) 22.dp else 5.dp
            val icon = if (spend.income) Icons.Rounded.SouthWest else when (spend.note.lowercase()) {
                "café", "padaria" -> Icons.Rounded.LocalCafe
                "mercado" -> Icons.Rounded.ShoppingCart
                "uber" -> Icons.Rounded.DirectionsCar
                else -> Icons.AutoMirrored.Rounded.ReceiptLong
            }
            SwipeToDismissBox(
                state = rememberSwipeToDismissBoxState(),
                modifier = Modifier.clip(RoundedCornerShape(top, top, bottom, bottom)),
                enableDismissFromStartToEnd = false,
                onDismiss = { onRemove(spend) },
                backgroundContent = {
                    Box(
                        Modifier.fillMaxSize().background(colors.errorContainer).padding(end = 20.dp),
                        contentAlignment = Alignment.CenterEnd,
                    ) { Icon(Icons.Rounded.Delete, "Apagar lançamento", tint = colors.onErrorContainer) }
                },
            ) {
                Row(
                    Modifier.fillMaxWidth()
                        .background(colors.surfaceContainer).clickable { onEdit(spend.id) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier.size(38.dp).background(colors.surfaceContainerHighest, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) { Icon(icon, null, Modifier.size(20.dp)) }
                    Text(
                        spend.note.ifBlank { if (spend.income) "Entrada" else "Gasto" },
                        Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis,
                    )
                    Column(horizontalAlignment = Alignment.End) {
                        Text(
                            if (spend.income) "+ ${money(-spend.amount, spend.currency)}" else money(spend.amount, spend.currency),
                            style = MaterialTheme.typography.titleSmall,
                            color = if (spend.income) colors.tertiary else colors.onSurface,
                        )
                        if (spend.currency != month.main) {
                            Text(
                                month.cost(spend)?.let { "≈ ${money(abs(it), month.main)}" } ?: "Sem cotação",
                                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                            )
                        }
                    }
                    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant)
                }
            }
        }
        if (summary != null) {
            item {
                var expanded by rememberSaveable { mutableStateOf(false) }
                Row(
                    Modifier.fillMaxWidth().clickable { expanded = !expanded }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
                    Text("De onde vem o valor do dia", style = MaterialTheme.typography.bodyMedium)
                }
                if (expanded) Calculation(summary, month.main)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SpendEditor(
    spend: Spend?,
    currency: String?,
    currencies: List<String>,
    onSave: (String, Amount, String) -> Unit,
    onDelete: () -> Unit,
    onDismiss: () -> Unit,
    onCurrencyPicked: (String) -> Unit,
    repeatEntry: Boolean = false,
) {
    val code = spend?.currency ?: currency?.takeIf { it in currencies } ?: currencies.first()
    var income by rememberSaveable { mutableStateOf(spend?.income ?: false) }
    val focus = LocalFocusManager.current
    var note by rememberSaveable { mutableStateOf(spend?.note.orEmpty()) }
    var value by rememberSaveable(stateSaver = TextFieldValue.Saver) {
        val text = spend?.amountText().orEmpty()
        mutableStateOf(TextFieldValue(text, TextRange(text.length)))
    }
    var invalid by rememberSaveable { mutableStateOf(false) }
    var showKeys by remember { mutableStateOf(true) }
    val accent = MaterialTheme.colorScheme.tertiary
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedLabelColor = accent, focusedBorderColor = accent, cursorColor = accent,
    )
    fun submit(another: Boolean = false) {
        val parsed = spendAmount(value.text, income, spend)
        if (parsed == null) {
            invalid = true
            return
        }
        onSave(code, parsed, note.trim())
        if (another) {
            focus.clearFocus()
            note = ""
            value = TextFieldValue()
            invalid = false
            showKeys = true
        } else {
            onDismiss()
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetMaxWidth = 480.dp,
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (spend == null) "Novo lançamento" else "Editar lançamento",
                    Modifier.weight(1f), style = MaterialTheme.typography.headlineSmall,
                )
                IconButton(onClick = onDismiss) { Icon(Icons.Rounded.Close, "Fechar") }
            }
            Choices(listOf("Gasto", "Entrada"), if (income) 1 else 0) {
                income = it == 1
                invalid = false
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (spend == null && currencies.size > 1) {
                    CurrencyChoice(currencies, code, onCurrencyPicked)
                } else {
                    Text(code)
                }
                OutlinedTextField(
                    value = value,
                    onValueChange = { value = it; invalid = false },
                    modifier = Modifier.weight(1f).onFocusChanged { if (it.isFocused) showKeys = true },
                    label = { Text("Valor") },
                    colors = fieldColors,
                    placeholder = { Text("0,00") },
                    isError = invalid,
                    keyboardOptions = KeyboardOptions(showKeyboardOnFocus = false, imeAction = ImeAction.Next),
                    singleLine = true, shape = RoundedCornerShape(16.dp),
                    textStyle = MaterialTheme.typography.headlineSmall,
                )
            }
            val calculation = spendAmount(value.text, income, spend)
            if (invalid) {
                Text("Digite um valor positivo ou uma conta como 4,50+2.", color = MaterialTheme.colorScheme.error)
            } else if (calculation?.expression != null) {
                Text("= ${money(abs(calculation.value), code)}", color = accent)
            }
            OutlinedTextField(
                value = note,
                onValueChange = { note = it.take(200) },
                modifier = Modifier.fillMaxWidth().onFocusChanged { showKeys = !it.isFocused },
                label = { Text(if (income) "De onde?" else "Com o quê?") },
                colors = fieldColors,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { submit() }),
                singleLine = true, shape = RoundedCornerShape(16.dp),
            )
            if (showKeys) {
                AmountKeys { key ->
                    if (key == "C") {
                        value = TextFieldValue()
                        invalid = false
                        return@AmountKeys
                    }
                    val selection = value.selection
                    val deleting = key == "⌫"
                    val from = if (deleting && selection.collapsed) (selection.min - 1).coerceAtLeast(0) else selection.min
                    val insert = if (deleting) "" else key
                    value = TextFieldValue(
                        value.text.replaceRange(from, selection.max, insert),
                        TextRange(from + insert.length),
                    )
                    invalid = false
                }
            }
            Button(
                onClick = { submit() },
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = value.text.isNotBlank(),
            ) { Text(if (spend == null) "Lançar" else "Salvar") }
            if (repeatEntry && spend == null) {
                TextButton(
                    onClick = { submit(another = true) }, modifier = Modifier.fillMaxWidth(),
                    enabled = value.text.isNotBlank(),
                    colors = ButtonDefaults.textButtonColors(contentColor = accent),
                ) { Text("Lançar e continuar") }
            }
            if (spend != null) {
                TextButton(onClick = onDelete, modifier = Modifier.fillMaxWidth()) {
                    Text("Apagar lançamento", color = MaterialTheme.colorScheme.error)
                }
            }
            Spacer(Modifier.height(4.dp))
        }
    }
}

@Composable
private fun AmountKeys(onKey: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for (row in listOf("123+(", "456-)", "789*C", ",0/⌫")) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (key in row) {
                    Surface(
                        onClick = { onKey(key.toString()) },
                        modifier = Modifier.weight(if (key == '0') 2f else 1f).heightIn(min = 48.dp),
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surface,
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            if (key == '⌫') Icon(Icons.AutoMirrored.Rounded.Backspace, "Apagar dígito")
                            else Text(
                                when (key) {
                                    '*' -> "×"
                                    '/' -> "÷"
                                    else -> key.toString()
                                },
                                style = MaterialTheme.typography.titleLarge,
                            )
                        }
                    }
                }
            }
        }
    }
}
