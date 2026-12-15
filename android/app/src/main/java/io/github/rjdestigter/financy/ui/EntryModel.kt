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

    /** How a save ended. `done` is null when there's nothing to add to the notice: a newer file opened, a failed write. */
    data class Ended(val form: EntryForm, val session: Long, val done: EntryDone?)

    private val _saving = MutableStateFlow<Saving?>(null)
    val saving: StateFlow<Saving?> = _saving.asStateFlow()

    private val _refused = MutableStateFlow<String?>(null)
    /** The engine's refusal of the last save, in its words, for the form to show. */
    val refused: StateFlow<String?> = _refused.asStateFlow()

    private val _ended = MutableStateFlow<Ended?>(null)
    val ended: StateFlow<Ended?> = _ended.asStateFlow()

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

    /** The shell has acted on `ended`. */
    fun handled() {
        _ended.value = null
    }

    /** A form opens afresh: no refusal of an earlier one. */
    fun opened() {
        _refused.value = null
    }

    private fun finish(form: EntryForm, session: Long, done: EntryDone?) {
        _saving.value = null
        _ended.value = Ended(form, session, done)
    }
}
