package io.github.rjdestigter.financy.ui

import androidx.lifecycle.ViewModel
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.engine.Answer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject

/**
 * The add button's forms' saves, kept out of the screens so a rotation mid-save loses nothing. The shell closes the form
 * when its save ends; the form keeps Close, Back and its action off until then, so one save can't end another's form.
 */
class EntryModel : ViewModel() {
    /** A save on its way: the form and the household it was sent to. */
    data class Saving(val form: EntryForm, val session: Long)

    /** A save ended: its form closes. */
    data class Ended(val form: EntryForm, val session: Long)

    /** What a save did, for the snackbar with Undo: kept until the snackbar goes, so a rotation shows it again. */
    data class Said(val session: Long, val done: EntryDone)

    private val _saving = MutableStateFlow<Saving?>(null)
    val saving: StateFlow<Saving?> = _saving.asStateFlow()

    private val _refused = MutableStateFlow<String?>(null)
    /** The engine's refusal of the last save, in its words, for the form to show. */
    val refused: StateFlow<String?> = _refused.asStateFlow()

    private val _ended = MutableStateFlow<Ended?>(null)
    val ended: StateFlow<Ended?> = _ended.asStateFlow()

    private val _said = MutableStateFlow<Said?>(null)
    val said: StateFlow<Said?> = _said.asStateFlow()

    /**
     * Sends a form's change through the model, so a shared file is saved by the Mac's rule. `describe` turns the answer
     * into the snackbar's words; it gets everything else from the values sent, not from the form as it is by then.
     */
    fun send(model: HouseholdModel, form: EntryForm, request: JSONObject, describe: (JSONObject) -> EntryDone) {
        val session = model.state.value.household?.session ?: return
        if (_saving.value?.session == session) return
        _saving.value = Saving(form, session)
        _refused.value = null
        // A write that failed leaves the change in the engine, saved with the next one: the form closes rather than
        // offering to send it again, which would record it twice.
        model.change(request, failed = { finish(form, session, null) }) { answer ->
            when {
                model.state.value.household?.session != session -> finish(form, session, null)
                answer is Answer.Refused -> {
                    _saving.value = null
                    _refused.value = answer.message
                }
                answer is Answer.Ok -> finish(form, session, describe(answer.result))
            }
        }
    }

    /** The shell has closed the form `ended` named. */
    fun handled() {
        _ended.value = null
    }

    /** The snackbar for `said` has gone: dismissed, timed out or undone. */
    fun heard() {
        _said.value = null
    }

    /** A form opens afresh: no refusal of an earlier one. */
    fun opened() {
        _refused.value = null
    }

    private fun finish(form: EntryForm, session: Long, done: EntryDone?) {
        _saving.value = null
        _ended.value = Ended(form, session)
        // Nothing to add to the notice when a newer file opened or the write failed.
        _said.value = done?.let { Said(session, it) }
    }
}
