package app.maimoni.android

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.time.YearMonth
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

internal enum class Transfer { Recover, Choose, Local, Account, ConfirmLocal, ConfirmAccount }

internal class Store(app: Application) : AndroidViewModel(app) {
    private val storage = Storage(app)
    @OptIn(ExperimentalCoroutinesApi::class)
    private val disk = Dispatchers.IO.limitedParallelism(1)
    private val network = Mutex()
    private var identity by mutableStateOf(Identity())
    private var saving: Deferred<Boolean>? = null
    private var scheduled: Job? = null
    private var pendingSession: Session? = null
    private var signingIn: Http? = null
    private val fetching = mutableStateListOf<Pair<Http?, String>>()
    val refreshingRates get() = fetching.isNotEmpty()
    var today by mutableStateOf(LocalDate.now())
        private set
    private var retrying = false

    var http by mutableStateOf<Http?>(null)
        private set
    var state by mutableStateOf(SyncState(Budget(emptyList(), emptyList())))
        private set
    var ready by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set
    var syncing by mutableStateOf(false)
        private set
    var lastSync by mutableStateOf<Instant?>(null)
        private set
    var stalled by mutableStateOf(false)
        private set
    var hasLocal by mutableStateOf(false)
        private set
    var backup by mutableStateOf(false)
        private set
    var onboarded by mutableStateOf(false)
        private set
    var purge by mutableStateOf(false)
        private set
    var transfer by mutableStateOf<Transfer?>(null)
    var setupComplete by mutableStateOf<Boolean?>(null)
    var quickEntry by mutableStateOf(false)
    var moving by mutableStateOf(false)
    var notice by mutableStateOf<String?>(null)
    var error by mutableStateOf<String?>(null)
    var promptBackup by mutableStateOf(false)
    val session get() = identity.session
    val preview = BuildConfig.DEBUG && BuildConfig.APPLICATION_ID.endsWith(".preview")
    val local get() = identity.local
    val budget get() = state.budget
    val pending get() = state.pending.isNotEmpty() || state.conflicts.isNotEmpty()
    val transferEmail get() = pendingSession?.email.orEmpty()

    init { load() }

    private fun job(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                network.withLock { action() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is ApiException && e.status == 401 && session != null) expire()
                else error = (e as? ApiException)?.message ?: "Não foi possível concluir. Verifique os dados e tente novamente."
            } finally {
                busy = false
            }
        }
    }

    fun load() = job {
        if (preview) {
            val app = getApplication<Application>()
            val data = app.assets.open("preview.json").bufferedReader().use { it.readText() }
            openLocal(importBudget(JSONObject(data)))
            ready = true
            return@job
        }
        val saved = withContext(disk) {
            val identity = storage.readIdentity()
            if (identity.local || identity.session != null) identity else storage.restoreFlutterAccount() ?: identity
        }
        hasLocal = saved.local || withContext(disk) { storage.hasLocal }
        when {
            saved.local -> {
                identity = saved
                openLocal()
            }
            saved.session != null -> {
                identity = saved
                val copy = withContext(disk) { storage.readAccount(saved.session.id) }
                if (copy == null) {
                    val client = Http(saved.session.token)
                    activate(saved.session, client, SyncState(client.snapshot(saved.session.id)))
                } else attach(saved.session, copy)
            }
            else -> identity = saved
        }
        ready = true
        resume()
    }

    private suspend fun identify(next: Identity) {
        withContext(disk) { storage.save(next) }
        identity = next
    }

    private fun save() {
        val owner = session?.id
        val copy = state
        val complete = onboarded
        saving = viewModelScope.async(disk) {
            try {
                if (owner == null) storage.saveLocal(copy.budget, complete) else storage.saveAccount(owner, copy)
                true
            } catch (_: Exception) {
                withContext(Dispatchers.Main) { error = "Não foi possível salvar no aparelho. Verifique o espaço livre." }
                false
            }
        }
    }

    private suspend fun openLocal(imported: Budget? = null) {
        val saved = withContext(disk) {
            if (imported != null) imported to true else storage.local() ?: (Budget(emptyList(), emptyList()) to false)
        }
        withContext(disk) { storage.saveLocal(saved.first, saved.second) }
        identify(identity.copy(local = true, session = null))
        hasLocal = true
        http = null
        state = SyncState(saved.first)
        onboarded = saved.second
        backup = storage.backup
        moving = false
        stalled = false
    }

    fun startLocal() = job { openLocal() }

    fun changeBackup(value: Boolean) = job {
        withContext(disk) { storage.setBackup(value) }
        backup = storage.backup
        promptBackup = false
    }

    fun importFile(uri: Uri) = job {
        val imported = withContext(disk) {
            val text = getApplication<Application>().contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
            try {
                importBudget(JSONObject(requireNotNull(text)))
            } catch (_: Exception) {
                throw ApiException("O arquivo não é uma exportação válida do maimoni.")
            }
        }
        val first = !local
        openLocal(imported.withLiveRates(budget.liveRates).copy(rateInfo = budget.rateInfo))
        promptBackup = first
        if (!first) notice = "Dados importados."
    }

    fun exportFile(uri: Uri, source: Transfer?) = job {
        if (source == null && !local) drain()
        val remote = when (source) {
            Transfer.Local -> requireNotNull(signingIn)
            Transfer.Account -> null
            null -> if (local) null else requireNotNull(http)
            else -> throw ApiException("Selecione os dados para exportar novamente.")
        }
        val data = if (remote == null) budget.exportJson() else {
            val exported = remote.request("GET", "/data/export").data as? JSONObject
                ?: throw ApiException("Não foi possível obter uma cópia da conta.")
            withContext(disk) { importBudget(exported) }
            exported
        }
        withContext(disk) {
            requireNotNull(getApplication<Application>().contentResolver.openOutputStream(uri, "wt")).bufferedWriter().use {
                it.write(data.toString(2))
            }
        }
        if (source != null) confirmReplacement(source) else notice = "Dados exportados."
    }

    private fun attach(user: Session, copy: SyncState) {
        lateinit var client: Http
        client = Http(user.token) { renewed ->
            if (http === client) {
                val next = identity.copy(session = session?.copy(token = renewed))
                identity = next
                viewModelScope.launch(disk) { runCatching { storage.save(next) } }
            }
        }
        http = client
        lastSync = null
        state = copy
        onboarded = user.onboarded
        moving = false
        transfer = null
        pendingSession = null
        signingIn = null
        stalled = false
        purge = false
    }

    private suspend fun activate(user: Session, client: Http, copy: SyncState, migrated: Boolean = false) {
        val next = user.copy(token = client.token ?: user.token, onboarded = migrated || user.onboarded)
        // Keep the local budget until both the validated snapshot and credentials are durable.
        withContext(disk) { storage.saveAccount(user.id, copy) }
        identify(identity.copy(session = next, local = false))
        attach(next, copy)
        if (migrated) {
            withContext(disk) { storage.forgetLocal() }
            hasLocal = false
        }
        resume()
    }

    fun authenticate(user: Session) = job {
        val client = Http(user.token)
        pendingSession = user
        signingIn = client
        try {
            val prior = withContext(disk) { storage.readAccount(user.id) }
            when {
                !local -> activate(user, client, prior ?: SyncState(client.snapshot(user.id)))
                prior != null && (prior.pending.isNotEmpty() || prior.conflicts.isNotEmpty()) -> transfer = Transfer.Recover
                else -> migrate(null)
            }
        } catch (e: Exception) {
            if (signingIn != null) abandon()
            throw e
        }
    }

    fun confirmReplacement(source: Transfer) {
        transfer = if (source == Transfer.Local) Transfer.ConfirmLocal else Transfer.ConfirmAccount
    }

    fun continueTransfer() = job {
        val user = requireNotNull(pendingSession)
        when (transfer) {
            Transfer.Recover -> {
                val prior = withContext(disk) { storage.readAccount(user.id) }
                activate(user, requireNotNull(signingIn), requireNotNull(prior))
            }
            Transfer.ConfirmLocal -> migrate("local")
            Transfer.ConfirmAccount -> migrate("account")
            Transfer.Choose -> migrate("merge")
            else -> Unit
        }
    }

    private suspend fun migrate(strategy: String?) {
        val user = requireNotNull(pendingSession)
        val client = requireNotNull(signingIn)
        val snapshot = try {
            client.importLocal(user.id, budget, strategy)
        } catch (e: ApiException) {
            if (strategy != null || e.status != 409) throw e
            transfer = Transfer.Choose
            return
        }
        activate(user, client, SyncState(snapshot.withLiveRates(budget.liveRates).copy(rateInfo = budget.rateInfo)), migrated = true)
    }

    private suspend fun abandon() {
        val token = signingIn?.token
        signingIn = null
        pendingSession = null
        transfer = null
        if (token != null) {
            identify(identity.copy(revoked = identity.revoked + token))
            revoke()
        }
    }

    fun cancelTransfer() = job { abandon() }

    private fun revoke() {
        if (retrying || identity.revoked.isEmpty()) return
        retrying = true
        viewModelScope.launch {
            try {
                for (token in identity.revoked) {
                    runCatching { Http(token).signOut() }.onSuccess {
                        network.withLock { identify(identity.copy(revoked = identity.revoked - token)) }
                    }
                }
            } finally { retrying = false }
        }
    }

    private suspend fun expire() {
        identify(identity.copy(session = null))
        detach()
        error = "Sua sessão expirou. Entre de novo para recuperar suas alterações."
    }

    private fun detach() {
        setupComplete = null
        lastSync = null
        quickEntry = false
        http = null
        state = SyncState(Budget(emptyList(), emptyList()))
        onboarded = false
        moving = false
        stalled = false
        purge = false
    }

    fun signOut(keepCopy: Boolean) = job {
        val user = session
        if (keepCopy && pending) throw ApiException("Envie ou revise as alterações antes de copiar os dados.")
        val copy = if (keepCopy) importBudget(http!!.request("GET", "/data/export").data as JSONObject)
            .withLiveRates(budget.liveRates).copy(rateInfo = budget.rateInfo) else null
        if (copy != null) withContext(disk) {
            if (storage.local() != null) throw ApiException("Há um orçamento local guardado. Saia e recupere-o antes de importar outra cópia.")
            storage.saveLocal(copy, true)
        }
        identify(Identity(local = keepCopy, revoked = identity.revoked + listOfNotNull(session?.token)))
        detach()
        if (user != null) withContext(disk) { storage.forgetAccount(user.id) }
        if (copy != null) {
            openLocal(copy)
            promptBackup = true
        }
        revoke()
    }

    fun change(next: Budget) {
        if (busy || next == budget) return
        if (local) {
            state = SyncState(next)
        } else {
            val write = onlineRequest(budget, next)
            if (write != null) {
                job {
                    drain()
                    if (state.conflicts.isNotEmpty()) throw ApiException("Revise os conflitos antes de continuar.")
                    requireNotNull(http).send(write)
                    pull()
                }
                return
            }
            state = state.change(next)
            schedule()
        }
        save()
    }

    private fun schedule() {
        scheduled?.cancel()
        scheduled = viewModelScope.launch {
            delay(if (stalled) 30_000L else 450L)
            refresh()
        }
    }

    fun resolve(conflict: Conflict, keep: Boolean) {
        state = state.resolve(conflict, keep)
        save()
        schedule()
    }

    private suspend fun drain() {
        while (true) {
            val request = state.request() ?: return
            if (saving?.await() == false) {
                save()
                if (saving?.await() == false) throw ApiException("Não foi possível salvar as alterações no aparelho.")
            }
            val next = try {
                val result = requireNotNull(http).send(request)
                state.reply(200, result.data as? JSONObject)
            } catch (e: ApiException) {
                if (e.status !in listOf(400, 404, 409) || e.data?.has("error") != true) throw e
                state.reply(e.status, e.data)
            }
            state = next
            save()
        }
    }

    private suspend fun pull() {
        val owner = requireNotNull(session)
        val remote = http!!.snapshot(owner.id)
        if (state.pending.isEmpty()) {
            state = state.pull(remote)
            save()
        }
    }

    fun finish(create: Boolean) = job {
        val date = YearMonth.now()
        if (!local) drain()
        if (create && budget.months.none { it.date == date }) {
            val month = budget.newMonth(date, true)
            if (local) state = SyncState(budget.put(month)) else {
                requireNotNull(http).send(requireNotNull(onlineRequest(budget, budget.put(month))))
                pull()
            }
        }
        if (!local) {
            http!!.finishOnboarding()
            identify(identity.copy(session = session!!.copy(onboarded = true)))
        }
        setupComplete = create
        onboarded = true
        save()
    }

    fun clearData() = job {
        if (local) {
            state = SyncState(budget.copy(template = emptyList(), months = emptyList()))
            save()
        } else {
            require(purge)
            drain()
            if (state.conflicts.isNotEmpty()) throw ApiException("Revise as alterações antes de apagar.")
            http!!.request("DELETE", "/data")
            state = SyncState(budget.copy(template = emptyList(), months = emptyList()))
            save()
            pull()
        }
        notice = "Meses e template apagados."
    }

    fun updateDate() {
        today = LocalDate.now()
    }

    fun resume() {
        updateDate()
        revoke()
        if (session != null) refresh(checkSession = true)
    }

    private var recheckSession = false

    fun refresh(checkSession: Boolean = false) {
        val client = http ?: return
        if (syncing) {
            if (checkSession) recheckSession = true
            return
        }
        syncing = true
        viewModelScope.launch {
            try {
                network.withLock {
                    if (client !== http) return@withLock
                    if (checkSession) {
                        val user = client.checkSession()
                        if (user == null || user.id != session?.id) {
                            expire()
                            return@withLock
                        }
                        if (user != session) {
                            identify(identity.copy(session = user))
                            onboarded = user.onboarded
                        }
                    }
                    drain()
                    pull()
                    stalled = false
                    lastSync = Instant.now()
                    android.util.Log.i("MaimoniSync", if (pending) "Review pending" else "Sync complete")
                    if (checkSession) {
                        try {
                            purge = (client.request("GET", "/flags").data as? JSONObject)?.optBoolean("purge") == true
                        } catch (_: ApiException) {
                            purge = false
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (client === http) {
                    if (e is ApiException && e.status == 401) network.withLock { if (client === http) expire() }
                    else {
                        stalled = true
                        android.util.Log.w("MaimoniSync", "Sync failed")
                    }
                }
            } finally {
                syncing = false
                if (recheckSession) {
                    recheckSession = false
                    refresh(checkSession = true)
                } else if (http != null && state.pending.isNotEmpty()) schedule()
            }
        }
    }

    fun refreshBudget(base: String) {
        if (!local) refresh()
        if (budget.currencies.size > 1) refreshRates(base)
    }

    fun refreshRates(base: String, manual: Boolean = true) {
        val client = http
        if (!manual && local && budget.rateInfo[base]?.fresh(Instant.now()) == true) return
        if (client to base in fetching) return
        fetching.add(client to base)
        viewModelScope.launch {
            try {
                val (quotes, info) = rates(base, client)
                if (client === http && (local || session != null)) {
                    state = state.copy(budget = budget.withLiveRates(budget.liveRates + (base to quotes))
                        .copy(rateInfo = budget.rateInfo + (base to info)))
                    save()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (client !== http || !local && session == null) return@launch
                budget.rateInfo[base]?.let { info ->
                    state = state.copy(budget = budget.copy(rateInfo = budget.rateInfo + (base to info.copy(stale = true))))
                    save()
                }
                if (manual) error = "Não foi possível atualizar as cotações. As anteriores foram mantidas."
            } finally {
                fetching.remove(client to base)
            }
        }
    }
}

internal suspend fun Http.snapshot(id: String) =
    snapshotBudget(request("GET", "/sync/snapshot").data as JSONObject, id)

internal suspend fun Http.importLocal(id: String, budget: Budget, strategy: String?): Budget {
    val path = "/data/import" + (strategy?.let { "?strategy=$it" } ?: "")
    return snapshotBudget(request("POST", path, budget.exportJson()).data as JSONObject, id)
}
