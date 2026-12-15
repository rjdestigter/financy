package io.github.rjdestigter.financy

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.rjdestigter.financy.engine.Answer
import io.github.rjdestigter.financy.engine.Engine
import io.github.rjdestigter.financy.engine.NativeEngine
import io.github.rjdestigter.financy.file.AppKeptFiles
import io.github.rjdestigter.financy.file.KeptCopy
import io.github.rjdestigter.financy.file.SafDocument
import io.github.rjdestigter.financy.file.SaveResult
import io.github.rjdestigter.financy.file.SharedFile
import java.io.File
import java.io.IOException
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** What's open: the made-up household, or a data file from a shared folder. */
sealed interface Household {
    val session: Long

    data class Demo(override val session: Long) : Household

    data class Shared(override val session: Long, val file: SharedFile, val uri: Uri) : Household {
        val name: String get() = file.document.name.substringBeforeLast('.', file.document.name)
    }
}

data class AppState(
    val household: Household? = null,
    val opening: Boolean = false,
    /** A plain sentence to show until it's dismissed. */
    val message: String? = null,
    /** The oldest save kept on the phone (the file changed elsewhere), waiting to be put beside the file. */
    val pendingCopy: KeptCopy? = null,
)

/** Opens and closes households, and saves a shared file by the Mac's rule. The screens (#428–#432) build on it. */
class HouseholdModel(app: Application) : AndroidViewModel(app) {
    private val resolver = app.contentResolver
    private val prefs = app.getSharedPreferences("financy", 0)
    private val kept = AppKeptFiles(app.filesDir)
    private val lock = Mutex()
    private var engine: Engine? = null
    /** A change the engine made that isn't in the shared file yet: set until a save writes it or keeps it as a copy. */
    private var unsaved = false
    /** Set once Android clears the model: a session opened after that is closed straight away. */
    private var cleared = false

    private val _state = MutableStateFlow(AppState())
    val state: StateFlow<AppState> = _state.asStateFlow()

    init {
        // Saves kept on the phone that weren't put beside the file yet, also when Android ended the app meanwhile.
        refreshPending()
        // The file opened last time, while the permission to it is still held.
        val last = prefs.getString(LAST_FILE, null)?.let(Uri::parse)
        if (last != null && resolver.persistedUriPermissions.any { it.uri == last && it.isWritePermission }) {
            openFile(last, remember = false)
        }
    }

    fun openDemo() = perform {
        val answer = engine().demo(LocalDate.now())
        val session = sessionOf(answer) ?: return@perform
        replace(Household.Demo(session))
    }

    fun openFile(uri: Uri, remember: Boolean = true) = perform {
        if (remember) {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            resolver.takePersistableUriPermission(uri, flags)
        }
        val household = open(uri) ?: return@perform
        if (remember) rememberOnly(uri)
        replace(household)
    }

    /** Back to the start, forgetting the file. */
    fun close() = perform {
        closeSession()
        prefs.edit().remove(LAST_FILE).apply()
        _state.update { it.copy(household = null) }
    }

    /** A change to the household (`markPaid`, `record` …): saved to a shared file when the engine says it changed. */
    fun change(request: JSONObject, done: (Answer) -> Unit = {}) = change(request, failed = {}, done)

    /** As `change`, with `failed` run instead of `done` when the step ends without an answer (the file out of reach). */
    fun change(request: JSONObject, failed: () -> Unit, done: (Answer) -> Unit) = perform(failed) {
        val household = _state.value.household ?: return@perform
        val answer = engine().call(household.session, request.put("today", LocalDate.now().toString()))
        if (answer is Answer.Ok && answer.result.optBoolean("dirty")) unsaved = true
        // Also a change an earlier save didn't get into the file: the engine counts it saved once it hands out bytes.
        if (unsaved && household is Household.Shared) save(household)
        withContext(Dispatchers.Main) { done(answer) }
    }

    /** A call that only reads (`context`, `ledger` …) on the open household: `done` gets the answer on the main thread. */
    fun read(request: JSONObject, done: (Answer) -> Unit) = perform {
        val household = _state.value.household ?: return@perform
        val answer = engine().call(household.session, request.put("today", LocalDate.now().toString()))
        withContext(Dispatchers.Main) { done(answer) }
    }

    /** Puts the copy kept on the phone in the document `target`, picked beside the file. */
    fun saveCopy(target: Uri) = perform {
        val copy = _state.value.pendingCopy ?: return@perform
        SafDocument.write(resolver, target, File(copy.path).readBytes())
        File(copy.path).delete()
        refreshPending()
        _state.update { it.copy(message = text(R.string.copy_saved)) }
    }

    fun dismissMessage() = _state.update { it.copy(message = null) }

    private suspend fun save(household: Household.Shared) {
        val bytes = engine().bytesToSave(household.session) ?: return
        when (val result = household.file.save(bytes, LocalDateTime.now())) {
            SaveResult.Saved -> unsaved = false
            is SaveResult.ChangedElsewhere -> {
                // Kept before anything else can fail, so "Save the copy" is offered whatever happens next.
                unsaved = false
                refreshPending()
                // The newer file, opened in place of this one; back to the start when it can't be.
                val newer = try {
                    open(household.uri)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.w(TAG, "The newer file didn't open", e)
                    null
                }
                if (newer != null) {
                    replace(newer)
                    _state.update { it.copy(message = text(R.string.changed_elsewhere)) }
                } else {
                    closeSession()
                    _state.update { it.copy(household = null, message = text(R.string.changed_elsewhere_not_opened)) }
                }
            }
        }
    }

    /** Every copy waits in the app's storage until it's saved beside the file: the oldest is offered first. */
    private fun refreshPending() = _state.update { it.copy(pendingCopy = kept.waiting().firstOrNull()) }

    /** Reads the file and opens it with the engine; null (with a message) when it can't be. */
    private fun open(uri: Uri): Household.Shared? {
        val document = SafDocument(resolver, uri, SafDocument.displayName(resolver, uri))
        val file = SharedFile.open(document, kept)
        // Brought up to date for today, but not saved until the next change: opening alone never writes to the file.
        val session = sessionOf(engine().open(file.opened, LocalDate.now())) ?: return null
        return Household.Shared(session, file, uri)
    }

    private fun sessionOf(answer: Answer): Long? = when (answer) {
        is Answer.Ok -> answer.result.getLong("session")
        is Answer.Refused -> {
            _state.update { it.copy(message = answer.message) }
            null
        }
    }

    private fun replace(household: Household) = synchronized(this) {
        closeSession()
        unsaved = false
        if (cleared) {
            engine?.close(household.session)
        } else {
            _state.update { it.copy(household = household) }
        }
    }

    private fun closeSession() = synchronized(this) {
        val household = _state.value.household ?: return@synchronized
        if (household is Household.Shared && unsaved) keepUnsaved(household)
        engine?.close(household.session)
    }

    /** A change a failed save left only in the engine, kept as a copy before its session ends. */
    private fun keepUnsaved(household: Household.Shared) {
        try {
            val bytes = engine?.bytesToSave(household.session) ?: return
            kept.keepCopy(SharedFile.copyName(household.file.document.name, LocalDateTime.now()), bytes)
            unsaved = false
            refreshPending()
        } catch (e: IOException) {
            Log.e(TAG, "A change couldn't be kept", e)
        }
    }

    /** The engine keeps sessions for the whole process: one this model opened ends with it. */
    override fun onCleared() {
        synchronized(this) {
            cleared = true
            closeSession()
        }
    }

    /** Keeps the permission to `uri` only, and opens it next time. */
    private fun rememberOnly(uri: Uri) {
        for (p in resolver.persistedUriPermissions) {
            if (p.uri != uri) resolver.releasePersistableUriPermission(p.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
        prefs.edit().putString(LAST_FILE, uri.toString()).apply()
    }

    private fun engine(): Engine = engine ?: NativeEngine.also {
        if (it.contract() != Engine.CONTRACT) throw IllegalStateException("contract ${it.contract()}")
        engine = it
    }

    /** One step at a time, off the main thread; a failure becomes a plain message, and `failed` runs. */
    private fun perform(failed: () -> Unit = {}, step: suspend () -> Unit) {
        viewModelScope.launch {
            lock.withLock {
                _state.update { it.copy(opening = true) }
                var finished = false
                try {
                    withContext(Dispatchers.IO) { step() }
                    finished = true
                } catch (e: IOException) {
                    _state.update { it.copy(message = text(R.string.cant_reach_file)) }
                } catch (e: SecurityException) {
                    _state.update { it.copy(message = text(R.string.cant_reach_file)) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.e(TAG, "A step failed", e)
                    _state.update { it.copy(message = text(R.string.engine_broken)) }
                } catch (e: UnsatisfiedLinkError) {
                    Log.e(TAG, "The engine didn't load", e)
                    _state.update { it.copy(message = text(R.string.engine_broken)) }
                } finally {
                    _state.update { it.copy(opening = false) }
                    if (!finished) failed()
                }
            }
        }
    }

    private fun text(id: Int): String = getApplication<Application>().getString(id)

    private companion object {
        const val LAST_FILE = "lastFile"
        const val TAG = "Financy"
    }
}
