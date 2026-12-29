package app.maimoni.android

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.Image
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.activity.viewModels
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.ui.unit.dp
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class Tab(val label: String, val icon: ImageVector) {
    Today("Hoje", Icons.Rounded.AccountBalanceWallet),
    Months("Meses", Icons.Rounded.CalendarMonth),
    Template("Template", Icons.Rounded.Dashboard),
}

private enum class Overlay { History, Settings, Review }
internal enum class Appearance(val label: String) { System("Sistema"), Light("Claro"), Dark("Escuro") }

private val gold = Color(0xFFFACC15)
private val black = Color(0xFF0A0A0A)

private fun palette(dark: Boolean): ColorScheme {
    val base = if (dark) darkColorScheme() else lightColorScheme()
    val ink = if (dark) Color.White else black
    val background = if (dark) black else Color.White
    val panel = if (dark) Color(0xFF1C1C1C) else Color(0xFFF3F3F3)
    val raised = if (dark) Color(0xFF303030) else Color(0xFFE7E7E7)
    val muted = if (dark) Color(0xFFBDBDBD) else Color(0xFF595959)
    return base.copy(
        primary = gold, onPrimary = black, primaryContainer = gold, onPrimaryContainer = black,
        secondary = ink, onSecondary = background, secondaryContainer = gold, onSecondaryContainer = black,
        tertiary = if (dark) gold else Color(0xFF785600), onTertiary = background,
        tertiaryContainer = raised, onTertiaryContainer = ink,
        background = background, onBackground = ink, surface = background, onSurface = ink,
        surfaceTint = Color.Transparent, surfaceVariant = raised, onSurfaceVariant = muted,
        surfaceContainerLowest = background, surfaceContainerLow = panel, surfaceContainer = panel,
        surfaceContainerHigh = raised, surfaceContainerHighest = raised,
        outline = muted, outlineVariant = if (dark) Color(0xFF404040) else Color(0xFFD4D4D4),
        inverseSurface = ink, inverseOnSurface = background, inversePrimary = if (dark) black else gold,
    )
}

class MainActivity : ComponentActivity() {
    private val store: Store by viewModels()

    private var reset by mutableStateOf<PasswordLink?>(null)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        reset = intent.dataString?.let { passwordLink(it) }
    }

    override fun onResume() {
        super.onResume()
        if (store.ready) store.resume()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        reset = intent.dataString?.let { passwordLink(it) }
        setContent {
            val prefs = getSharedPreferences("native", MODE_PRIVATE)
            var appearance by remember {
                val previous = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).getString("flutter.theme", null)
                val theme = prefs.getString("theme", previous)
                mutableStateOf(Appearance.entries.firstOrNull { it.name.equals(theme, ignoreCase = true) } ?: Appearance.System)
            }
            val dark = when (appearance) {
                Appearance.System -> isSystemInDarkTheme()
                Appearance.Dark -> true
                Appearance.Light -> false
            }
            DisposableEffect(dark) {
                val bars = if (dark) SystemBarStyle.dark(0) else SystemBarStyle.light(0, 0)
                enableEdgeToEdge(bars, bars)
                onDispose {}
            }
            MaterialTheme(colorScheme = remember(dark) { palette(dark) }) {
                Root(store, appearance) {
                    prefs.edit().putString("theme", it.name).apply()
                    appearance = it
                }
                reset?.let { link ->
                    key(link) { NewPassword(link, store::resume) { intent.data = null; reset = null } }
                }
            }
        }
    }
}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
internal fun Maimoni(store: Store, appearance: Appearance, onAppearance: (Appearance) -> Unit, files: Files) {
    val budget = store.budget
    var tab by rememberSaveable { mutableStateOf(Tab.Today) }
    var overlay by rememberSaveable { mutableStateOf<Overlay?>(null) }
    val screens = rememberSaveableStateHolder()
    val current = budget.months.find { it.date == YearMonth.from(store.today) }
    val settings = { overlay = Overlay.Settings }
    val back = { overlay = null }
    BackHandler(overlay != null || tab != Tab.Today) {
        if (overlay != null) back() else tab = Tab.Today
    }
    Surface(Modifier.fillMaxSize()) {
        BoxWithConstraints(Modifier.safeDrawingPadding()) {
            val expanded = maxWidth >= 720.dp
            Row(Modifier.fillMaxSize()) {
                if (expanded) {
                    NavigationRail(windowInsets = WindowInsets(0), header = {
                        Image(
                            painterResource(R.drawable.maimoni), null,
                            Modifier.padding(vertical = 16.dp).size(44.dp).clip(RoundedCornerShape(14.dp)),
                        )
                    }) {
                        Spacer(Modifier.height(24.dp))
                        Tab.entries.forEach { item ->
                            NavigationRailItem(
                                selected = item == tab,
                                onClick = { tab = item; overlay = null },
                                icon = { Icon(item.icon, null) },
                                label = { Text(item.label) },
                            )
                            Spacer(Modifier.height(16.dp))
                        }
                    }
                }
                Column(Modifier.weight(1f)) {
                    if (store.session != null && (store.pending || store.stalled)) {
                        SyncStatus(store) { overlay = Overlay.Review }
                    }
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        when (overlay) {
                            Overlay.Settings -> Settings(store, appearance, onAppearance, back, files)
                            Overlay.Review -> Review(store, back)
                            Overlay.History -> if (budget.months.isEmpty()) LaunchedEffect(Unit) { back() } else History(
                                budget, expanded, back, refreshing = store.syncing || store.refreshingRates,
                                onRefresh = store::refreshBudget,
                            ) { store.change(budget.put(it)) }
                            null -> PullToRefreshBox(
                                isRefreshing = store.syncing || store.refreshingRates,
                                onRefresh = { store.refreshBudget(if (tab == Tab.Today) current?.main ?: budget.main else budget.main) },
                            ) {
                                screens.SaveableStateProvider(tab.name) {
                                    if (tab == Tab.Today) {
                                        Column {
                                            Heading("Hoje", current?.summary()?.activeDay?.let { day ->
                                                current.date.atDay(day).format(dayFormat).replaceFirstChar { it.uppercase() }
                                            }) {
                                                if (budget.months.isNotEmpty()) {
                                                    IconButton(onClick = { overlay = Overlay.History }) {
                                                        Icon(Icons.Rounded.History, "Histórico")
                                                    }
                                                }
                                                IconButton(onClick = settings) { Icon(Icons.Rounded.Tune, "Ajustes") }
                                            }
                                            if (current == null) {
                                                Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
                                                    Text("O mês atual ainda não foi criado.")
                                                    var creating by rememberSaveable { mutableStateOf(false) }
                                                    if (budget.offered.isEmpty()) {
                                                        Button(onClick = settings) { Text("Ativar moedas") }
                                                    } else Button(onClick = { creating = true }) { Text("Criar mês") }
                                                    if (creating) MonthPicker(budget, { creating = false }, YearMonth.now()) {
                                                        store.change(budget.put(it))
                                                        creating = false
                                                        if (it.date != YearMonth.now()) tab = Tab.Months
                                                    }
                                                }
                                            } else {
                                                Today(
                                                    current, expanded, { store.change(budget.put(it)) },
                                                    today = store.today,
                                                    offered = budget.offered,
                                                    onRefreshRates = { store.refreshRates(it) },
                                                    onSettings = settings,
                                                    openSpend = store.quickEntry,
                                                    onSpendOpened = { store.quickEntry = false },
                                                )
                                            }
                                        }
                                    } else {
                                        Planning(budget, tab == Tab.Template, expanded, store::change, settings) { store.refreshRates(it) }
                                    }
                                }
                            }
                        }
                    }
                    UpdateNotice { overlay = Overlay.Settings }
                    if (!expanded && overlay == null) {
                        NavigationBar(windowInsets = WindowInsets(0)) {
                            Tab.entries.forEach { item ->
                                NavigationBarItem(
                                    selected = tab == item,
                                    onClick = { tab = item },
                                    icon = { Icon(item.icon, null) },
                                    label = { Text(item.label) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

internal val portuguese = Locale.forLanguageTag("pt-BR")
private val dayFormat = DateTimeFormatter.ofPattern("EEEE, d 'de' MMMM", portuguese)

@Composable
internal fun Heading(
    title: String,
    subtitle: String? = null,
    onBack: (() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 68.dp).padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (onBack != null) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") }
        }
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.headlineSmall)
            if (subtitle != null) {
                Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        actions()
    }
}
