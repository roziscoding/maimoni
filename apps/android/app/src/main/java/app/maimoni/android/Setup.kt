package app.maimoni.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import java.text.Normalizer
import java.time.YearMonth
import java.util.Currency
import java.util.Locale

private enum class SetupStep(val title: String, val description: String) {
    Welcome("Boas-vindas ao maimoni", "Descubra quanto pode gastar por dia depois das contas do mês."),
    Currencies("Quais moedas você usa?", "Marque todas as moedas que fazem parte do seu mês."),
    Main("Qual delas é a principal?", "O valor do dia será calculado nessa moeda. As outras entram convertidas."),
    Income("O que entra todo mês?", "Inclua o salário e outros valores que você recebe sempre."),
    Expenses("E o que sai todo mês?", "Inclua contas como aluguel e internet. Os gastos do dia a dia você registra quando acontecerem."),
    Backup("Guardar uma cópia no backup do celular?", "Sem conta, seus dados ficam neste aparelho. O backup do Google pode guardar uma cópia para quando você trocar de celular. Você pode mudar isso nos ajustes."),
    Daily("Seu primeiro mês", "O maimoni divide o que sobra depois das contas pelos dias que faltam, contando hoje."),
}

private val currencyNames = supportedCurrencies.associateWith { code ->
    Currency.getInstance(code).getDisplayName(portuguese).replaceFirstChar { it.titlecase(portuguese) }
}

private fun plain(name: String) = Normalizer.normalize(name.lowercase(), Normalizer.Form.NFD)
    .filterNot { it.category == CharCategory.NON_SPACING_MARK }

private fun matches(query: String, suggested: String?): List<String> {
    val first = listOfNotNull(suggested, "BRL", "EUR", "USD").distinct()
    val rest = (supportedCurrencies - first.toSet()).sortedBy { plain(currencyNames.getValue(it)) }
    val term = plain(query.trim())
    return (first + rest).filter { term in plain("$it ${currencyNames.getValue(it)}") }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun Setup(
    budget: Budget,
    local: Boolean,
    backup: Boolean,
    onBackup: (Boolean) -> Unit,
    onChange: (Budget) -> Unit,
    onFinish: (Boolean) -> Unit,
    onExit: () -> Unit,
) {
    val suggested = remember {
        runCatching { Currency.getInstance(Locale.getDefault())?.currencyCode }.getOrNull()
            ?.takeIf { it in supportedCurrencies }
    }
    var step by rememberSaveable { mutableStateOf(if (budget.offered.isEmpty()) SetupStep.Welcome else SetupStep.Income) }
    var picked by rememberSaveable { mutableStateOf(budget.offered.ifEmpty { listOfNotNull(suggested) }) }
    var main by rememberSaveable { mutableStateOf(picked.firstOrNull()) }
    var query by rememberSaveable { mutableStateOf("") }
    var editor by rememberSaveable { mutableStateOf<String?>(null) }
    var suggestion by rememberSaveable { mutableStateOf("") }
    var savingCurrencies by rememberSaveable { mutableStateOf(false) }
    var requestedBackup by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val steps = buildList {
        add(SetupStep.Welcome)
        add(SetupStep.Currencies)
        if (picked.size > 1) add(SetupStep.Main)
        add(SetupStep.Income)
        add(SetupStep.Expenses)
        if (local) add(SetupStep.Backup)
        add(SetupStep.Daily)
    }
    val index = steps.indexOf(step)
    val date = YearMonth.now()
    val existing = budget.months.any { it.date == date }
    val accent = MaterialTheme.colorScheme.tertiary
    val income = step == SetupStep.Income
    val entries = budget.template.filter { it.income == income }
    LaunchedEffect(requestedBackup, backup) {
        if (step == SetupStep.Backup && requestedBackup == backup) {
            requestedBackup = null
            step = SetupStep.Daily
        }
    }
    LaunchedEffect(savingCurrencies, budget.currencies) {
        if (savingCurrencies && budget.main == main && budget.offered.toSet() == picked.toSet()) {
            savingCurrencies = false
            step = SetupStep.Income
        }
    }
    fun back() {
        savingCurrencies = false
        requestedBackup = null
        if (index > 0) step = steps[index - 1] else onExit()
    }
    fun chooseBackup(enabled: Boolean) {
        requestedBackup = enabled
        if (enabled != backup) onBackup(enabled)
    }
    fun advance() {
        if (steps[index + 1] == SetupStep.Income) {
            val principal = main?.takeIf { it in picked } ?: picked.first()
            main = principal
            if (budget.main != principal || budget.offered.toSet() != picked.toSet()) {
                savingCurrencies = true
                onChange(budget.selectCurrencies(picked, principal))
                return
            }
        }
        step = steps[index + 1]
    }

    BackHandler { back() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 560.dp).fillMaxSize().imePadding()) {
            Heading("maimoni", onBack = if (index > 0) ::back else null) {
                TextButton(onClick = onExit) { Text(if (local) "Voltar ao início" else "Sair", color = accent) }
            }
            if (index > 0) LinearProgressIndicator(
                progress = { index.toFloat() / steps.lastIndex },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                trackColor = MaterialTheme.colorScheme.surfaceContainerHigh,
            )
            key(step) {
                LazyColumn(
                    Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(20.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    item {
                        Text(step.title, style = MaterialTheme.typography.headlineMedium)
                        Text(
                            step.description, Modifier.padding(vertical = 12.dp),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    when (step) {
                        SetupStep.Currencies -> {
                            item { SearchCurrency(query) { query = it } }
                            val results = matches(query, suggested)
                            if (results.isEmpty()) item { Text("Nenhuma moeda encontrada.") }
                            items(results, key = { it }) { code ->
                                val selected = code in picked
                                val required = selected && code in budget.offered && budget.uses(code)
                                ListItem(
                                    headlineContent = { Text(currencyNames.getValue(code)) },
                                    supportingContent = { Text(if (required) "$code · Em uso" else code) },
                                    trailingContent = { Checkbox(selected, onCheckedChange = null, enabled = !required) },
                                    modifier = Modifier.toggleable(value = selected, enabled = !required, role = Role.Checkbox) {
                                        savingCurrencies = false
                                        picked = if (selected) picked - code else picked + code
                                        if (picked.none { it == main }) main = picked.firstOrNull()
                                    },
                                )
                            }
                        }
                        SetupStep.Main -> items(picked, key = { it }) { code ->
                            ListItem(
                                headlineContent = { Text(currencyNames.getValue(code)) },
                                supportingContent = { Text(code) },
                                trailingContent = { RadioButton(code == main, onClick = null) },
                                modifier = Modifier.selectable(selected = code == main, role = Role.RadioButton) {
                                    savingCurrencies = false
                                    main = code
                                },
                            )
                        }
                        SetupStep.Income, SetupStep.Expenses -> {
                            val names = if (income) listOf("Salário", "Freelance")
                                else listOf("Aluguel", "Condomínio", "Internet", "Celular", "Luz", "Academia")
                            val used = entries.map { plain(it.name) }
                            item {
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    for (name in names.filterNot { plain(it) in used } + "") {
                                        AssistChip(
                                            onClick = {
                                                suggestion = name
                                                editor = ""
                                            },
                                            label = { Text(name.ifEmpty { if (income) "Outra entrada" else "Outra saída" }) },
                                            leadingIcon = { Icon(Icons.Rounded.Add, null, Modifier.size(18.dp)) },
                                        )
                                    }
                                }
                            }
                            items(entries, key = { it.id }) { item ->
                                ListItem(
                                    headlineContent = { Text(item.name) },
                                    trailingContent = { Text(money(item.amount, item.currency)) },
                                    modifier = Modifier.clickable { editor = item.id },
                                )
                            }
                        }
                        SetupStep.Backup -> if (backup) item { Text("O backup está ativado.", color = accent) }
                        SetupStep.Daily -> item {
                            val preview = Month(
                                date, budget.template, main = budget.main,
                                rates = budget.liveRates[budget.main].orEmpty(),
                            ).summary()
                            when {
                                existing -> Text("${date.name} já está criado.")
                                budget.template.isEmpty() -> Text("Você pode adicionar entradas e saídas depois.")
                                preview.amount == null -> Text("O valor diário aparece quando as cotações estiverem disponíveis.")
                                else -> {
                                    Text(money(preview.amount, budget.main), style = MaterialTheme.typography.displayMedium)
                                    Text("por dia em ${date.name.lowercase(portuguese)}")
                                    Text(
                                        "Saldo após as contas: ${money(preview.net, budget.main)}",
                                        Modifier.padding(top = 16.dp),
                                    )
                                    Text("Dias restantes: ${preview.days}")
                                }
                            }
                        }
                        SetupStep.Welcome -> Unit
                    }
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (step == SetupStep.Backup || step == SetupStep.Daily && !existing) {
                    TextButton(onClick = {
                        if (step == SetupStep.Daily) onFinish(false) else chooseBackup(false)
                    }) { Text("Agora não", color = accent) }
                }
                Button(
                    modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    enabled = step != SetupStep.Currencies || picked.isNotEmpty(),
                    onClick = {
                        when (step) {
                            SetupStep.Daily -> onFinish(true)
                            SetupStep.Backup -> chooseBackup(true)
                            else -> advance()
                        }
                    },
                ) {
                    Text(when (step) {
                        SetupStep.Welcome -> "Começar"
                        SetupStep.Backup -> "Ativar o backup"
                        SetupStep.Daily -> if (existing) "Concluir" else "Criar ${date.name.lowercase(portuguese)}"
                        SetupStep.Income, SetupStep.Expenses -> if (entries.isEmpty()) "Pular" else "Continuar"
                        else -> "Continuar"
                    })
                }
            }
        }
    }
    editor?.let { id ->
        val entry = entries.find { it.id == id }
        if (id.isNotEmpty() && entry == null) {
            LaunchedEffect(id) { editor = null }
            return@let
        }
        ItemEditor(
            item = entry, template = true, currencies = budget.offered,
            onDismiss = { editor = null },
            onSave = {
                onChange(budget.put(it))
                editor = null
            },
            onRemove = {
                onChange(budget.remove(it))
                editor = null
            },
            suggestedName = if (id.isEmpty()) suggestion else "",
            fixedKind = income,
        )
    }
}

@Composable
internal fun SetupComplete(withMonth: Boolean, onContinue: () -> Unit) {
    BackHandler(onBack = onContinue)
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.widthIn(max = 460.dp).verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Icon(Icons.Rounded.CheckCircle, null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.tertiary)
            Text("Tudo pronto", style = MaterialTheme.typography.headlineMedium)
            Text(if (withMonth) {
                "Registre seus gastos e feche o dia quando ele acabar. O que sobrar será dividido entre os próximos dias."
            } else {
                "Suas moedas e seus valores de todo mês já estão guardados. Crie o mês quando quiser começar."
            })
            Button(onClick = onContinue, modifier = Modifier.fillMaxWidth()) {
                Text(if (withMonth) "Registrar um gasto" else "Abrir o maimoni")
            }
        }
    }
}

@Composable
private fun SearchCurrency(query: String, onChange: (String) -> Unit) {
    val accent = MaterialTheme.colorScheme.tertiary
    OutlinedTextField(
        value = query, onValueChange = onChange, modifier = Modifier.fillMaxWidth(),
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = accent, focusedLabelColor = accent, cursorColor = accent,
        ),
        singleLine = true, label = { Text("Buscar moeda") },
        leadingIcon = { Icon(Icons.Rounded.Search, null) },
    )
}

@Composable
internal fun Currencies(budget: Budget, onChange: (Budget) -> Unit, onBack: () -> Unit) {
    val currencies = budget.currencies
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    var adding by rememberSaveable { mutableStateOf(false) }
    var requested by rememberSaveable { mutableStateOf<String?>(null) }
    var confirming by rememberSaveable { mutableStateOf(false) }
    val active = currencies.find { it.currency == selected }
    val accent = MaterialTheme.colorScheme.tertiary
    val unused = supportedCurrencies - currencies.map { it.currency }.toSet()
    LaunchedEffect(requested, currencies) {
        if (requested != null && currencies.any { it.currency == requested }) {
            requested = null
            adding = false
        }
        if (active == null) {
            selected = null
            confirming = false
        }
    }
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 600.dp).fillMaxSize()) {
            Heading("Moedas", onBack = onBack)
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 16.dp)) {
                item {
                    Text(if (currencies.isEmpty()) "A primeira moeda adicionada será a principal."
                        else "A moeda principal vale para os próximos meses. Os meses que já existem não mudam.")
                }
                val sorted = currencies.sortedWith(compareByDescending<UserCurrency> { it.main }.thenBy { it.currency })
                items(sorted, key = { it.currency }) { entry ->
                    ListItem(
                        headlineContent = { Text(currencyNames.getValue(entry.currency)) },
                        supportingContent = { Text(entry.currency) },
                        trailingContent = {
                            if (entry.main) Text("Principal", color = accent)
                            else if (!entry.enabled) Text("Desativada")
                        },
                        modifier = Modifier.clickable { selected = entry.currency },
                    )
                }
            }
            if (unused.isNotEmpty()) {
                Button(onClick = { adding = true }, modifier = Modifier.fillMaxWidth().padding(16.dp)) {
                    Icon(Icons.Rounded.Add, null)
                    Text("Adicionar moeda")
                }
            }
        }
    }

    if (adding) {
        var query by rememberSaveable { mutableStateOf("") }
        PlanSheet("Adicionar moeda", {
            adding = false
            requested = null
        }) {
            SearchCurrency(query) { query = it }
            val results = matches(query, null).filter { it in unused }
            if (results.isEmpty()) Text("Nenhuma moeda encontrada.")
            results.forEach { code ->
                ListItem(
                    headlineContent = { Text(currencyNames.getValue(code)) },
                    trailingContent = { Text(code) },
                    modifier = Modifier.clickable {
                        requested = code
                        onChange(budget.copy(currencies = currencies + UserCurrency(code, main = currencies.isEmpty())))
                    },
                )
            }
        }
    }
    if (active != null) {
        val code = active.currency
        val used = budget.uses(code)
        PlanSheet("${currencyNames.getValue(code)} · $code", onDismiss = { selected = null }) {
            if (active.main) {
                Text("Para desativar ou remover esta moeda, escolha outra como principal.")
            } else if (active.enabled) {
                Button(
                    onClick = {
                        onChange(budget.copy(currencies = currencies.map { it.copy(main = it.currency == code) }))
                        selected = null
                    },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Definir como principal") }
            }
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(
                    value = active.enabled, enabled = !active.main, role = Role.Switch,
                ) { enabled ->
                    onChange(budget.copy(currencies = currencies.map {
                        if (it.currency == code) it.copy(enabled = enabled) else it
                    }))
                },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text("Ativa")
                    Text("Disponível para novos itens e gastos", style = MaterialTheme.typography.bodySmall)
                }
                Switch(checked = active.enabled, enabled = !active.main, onCheckedChange = null)
            }
            if (used && !active.main) Text(
                if (active.enabled) "Esta moeda está em uso. Você pode desativá-la e manter o histórico."
                else "Esta moeda está em uso e faz parte do seu histórico.",
            )
            TextButton(onClick = { confirming = true }, enabled = !active.main && !used) {
                Text("Remover moeda", color = if (active.main || used) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error)
            }
        }
        if (confirming) {
            AlertDialog(
                onDismissRequest = { confirming = false },
                title = { Text("Remover ${currencyNames.getValue(code)}?") },
                text = { Text("Você pode adicionar a moeda novamente quando quiser.") },
                confirmButton = {
                    TextButton(
                        enabled = !active.main && !used,
                        onClick = {
                            onChange(budget.copy(currencies = currencies - active))
                            confirming = false
                            selected = null
                        },
                    ) { Text("Remover", color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = {
                    TextButton(onClick = { confirming = false }) { Text("Cancelar", color = accent) }
                },
            )
        }
    }
}
