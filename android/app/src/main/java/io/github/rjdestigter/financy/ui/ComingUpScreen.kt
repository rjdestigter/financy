package io.github.rjdestigter.financy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.R
import io.github.rjdestigter.financy.engine.Answer
import java.text.NumberFormat
import java.time.Duration
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/** How far ahead the screen looks, as the Mac's Coming up: the next two weeks. */
private const val DAYS_AHEAD = 14

/** Past midnight by this much before the list is read for the new day. */
private const val MIDNIGHT_SLACK_MS = 1_000L

/** One row of the engine's `upcoming` answer (docs/android.md › Calls). */
private data class Upcoming(
    val id: String,
    val date: LocalDate,
    val due: LocalDate,
    val name: String,
    val detail: String,
    val amount: Long,
    val accountID: String,
    val isLate: Boolean,
    val isEstimate: Boolean,
    val skipped: Boolean,
    val canMark: Boolean,
    val canSkip: Boolean,
    /** "paid", "received" or "done", for "Mark as …". */
    val verb: String?,
) {
    companion object {
        fun of(json: JSONObject) = Upcoming(
            id = json.getString("id"),
            date = LocalDate.parse(json.getString("date")),
            due = LocalDate.parse(json.getString("due")),
            name = json.getString("name"),
            detail = json.optString("detail"),
            amount = json.getLong("amount"),
            accountID = json.getString("accountID"),
            isLate = json.optBoolean("isLate"),
            isEstimate = json.optBoolean("isEstimate"),
            skipped = json.optBoolean("skipped"),
            canMark = json.optBoolean("canMark"),
            canSkip = json.optBoolean("canSkip"),
            verb = json.optString("verb").ifEmpty { null },
        )
    }
}

/** What the screen shows: the rows by day, and the accounts' names (the main chequing account goes unnamed). */
private data class ComingUp(
    val today: LocalDate,
    val days: List<Pair<LocalDate, List<Upcoming>>>,
    val accounts: Map<String, String>,
    val mainAccount: String?,
)

/** The next two weeks across all accounts: mark one as paid in a tap (Undo in the snackbar), skip one, or put it back. */
@Composable
fun ComingUpScreen(household: Household) {
    // A new session (a newer file opened, say) starts afresh: an old snackbar's Undo token means nothing to it.
    key(household.session) { ComingUpContent(household) }
}

@Composable
private fun ComingUpContent(household: Household) {
    val model: HouseholdModel = viewModel()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var shown by remember { mutableStateOf<ComingUp?>(null) }

    /** Set from a tap until the list is read again, so a second tap can't send the same change twice. */
    var busy by remember { mutableStateOf(false) }
    /** Set while a change waits for its answer: a step that fails (the file out of reach) ends without one. */
    var waiting by remember { mutableStateOf(false) }
    val opening = model.state.collectAsStateWithLifecycle().value.opening

    fun load() = read(model) {
        shown = it
        // A refresh read before a change still queued (on resume, say) leaves the rows waiting for that change.
        if (!waiting) busy = false
    }

    fun current() = model.state.value.household?.session == household.session

    /** Sends a change; `done` runs only if this screen's household is still the one open. */
    fun send(request: JSONObject, done: (Answer) -> Unit) {
        busy = true
        waiting = true
        model.change(request) { answer ->
            waiting = false
            if (current()) done(answer)
        }
    }

    /** One snackbar at a time; with `undo`, its Undo takes the change back. */
    fun show(message: String, undo: String? = null) {
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            val label = undo?.let { context.getString(R.string.upcoming_undo) }
            val result = snackbar.showSnackbar(message, label, withDismissAction = true, duration = SnackbarDuration.Long)
            if (result == SnackbarResult.ActionPerformed && undo != null && current()) {
                send(JSONObject().put("call", "undo").put("token", undo)) { undone ->
                    if (undone is Answer.Refused) show(undone.message)
                    load()
                }
            }
        }
    }

    /** Makes a change, then says what it did with Undo; not when the save behind it opened a newer file (its notice says). */
    fun act(request: JSONObject, message: (JSONObject) -> String) = send(request) { answer ->
        when (answer) {
            is Answer.Refused -> {
                busy = false
                show(answer.message)
            }
            is Answer.Ok -> {
                load()
                show(message(answer.result), answer.result.optString("undo").ifEmpty { null })
            }
        }
    }

    LaunchedEffect(Unit) { load() }

    // The model's step ended without an answer: its notice says why. The rows take taps again, read afresh.
    LaunchedEffect(opening) {
        if (!opening && waiting) {
            waiting = false
            busy = false
            load()
        }
    }

    // A new day: back in the app after midnight, or still on this screen when it passes.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        if (shown?.today?.let { it < LocalDate.now() } == true) load()
    }
    LaunchedEffect(shown?.today) {
        val today = shown?.today ?: return@LaunchedEffect
        val midnight = today.plusDays(1).atStartOfDay(ZoneId.systemDefault())
        delay(Duration.between(ZonedDateTime.now(), midnight).toMillis().coerceAtLeast(0) + MIDNIGHT_SLACK_MS)
        load()
    }

    // The snackbar sits below the list, not over it: on a small screen it would cover the row just changed.
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f).fillMaxWidth()) {
            val current = shown
            when {
                current == null -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                else -> ComingUpList(
                    current,
                    enabled = !busy,
                    onMark = { item ->
                        act(call("markPaid", item)) { result -> markedText(context, item, result, current) }
                    },
                    onSkip = { item ->
                        act(call("skip", item)) { context.getString(R.string.upcoming_skipped_one, item.name, dayShort(item.date)) }
                    },
                    onUnskip = { item ->
                        act(call("unskip", item)) { context.getString(R.string.upcoming_unskipped_one, item.name, dayShort(item.date)) }
                    },
                )
            }
        }
        SnackbarHost(snackbar)
    }
}

private fun call(name: String, item: Upcoming) = JSONObject().put("call", name).put("itemID", item.id)

/** Reads the accounts and the next two weeks, through the model so it waits for any change before it. */
private fun read(model: HouseholdModel, done: (ComingUp) -> Unit) {
    model.change(JSONObject().put("call", "context")) { context ->
        if (context !is Answer.Ok) return@change
        model.change(JSONObject().put("call", "upcoming").put("days", DAYS_AHEAD)) { upcoming ->
            if (upcoming !is Answer.Ok) return@change
            val accounts = context.result.getJSONArray("accounts")
            val names = (0 until accounts.length()).map(accounts::getJSONObject)
            val rows = upcoming.result.getJSONArray("items")
            val items = (0 until rows.length()).map { Upcoming.of(rows.getJSONObject(it)) }
            done(
                ComingUp(
                    today = LocalDate.parse(upcoming.result.getString("today")),
                    days = items.groupBy { it.date }.toList().sortedBy { it.first },
                    accounts = names.associate { it.getString("id") to it.getString("name") },
                    mainAccount = names.firstOrNull { it.getString("kind") == "chequing" }?.getString("id"),
                ),
            )
        }
    }
}

@Composable
private fun ComingUpList(
    shown: ComingUp,
    enabled: Boolean,
    onMark: (Upcoming) -> Unit,
    onSkip: (Upcoming) -> Unit,
    onUnskip: (Upcoming) -> Unit,
) {
    LazyColumn(Modifier.fillMaxSize().testTag("comingUp")) {
        item {
            Text(
                stringResource(R.string.coming_up_subtitle),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(vertical = 8.dp),
            )
        }
        if (shown.days.isEmpty()) {
            item { Text(stringResource(R.string.coming_up_nothing), style = MaterialTheme.typography.bodyLarge) }
        }
        for ((day, rows) in shown.days) {
            item(key = day.toString()) { DayHeader(day, shown.today) }
            items(rows, key = { it.id + if (it.skipped) ":skipped" else "" }) { item ->
                val account = shown.accounts[item.accountID]?.takeIf { item.accountID != shown.mainAccount }
                ItemRow(item, account, enabled, onMark = { onMark(item) }, onSkip = { onSkip(item) }, onUnskip = { onUnskip(item) })
                HorizontalDivider()
            }
        }
        item { Spacer(Modifier.height(16.dp)) }
    }
}

/** "Today · Tue Dec 15", "Tomorrow · Wed Dec 16", or "Thu Dec 17", as the Mac labels a day. */
@Composable
private fun DayHeader(day: LocalDate, today: LocalDate) {
    val relative = when (day) {
        today -> stringResource(R.string.upcoming_today)
        today.plusDays(1) -> stringResource(R.string.upcoming_tomorrow)
        else -> null
    }
    Text(
        if (relative == null) dayShort(day) else "$relative · ${dayShort(day)}",
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 20.dp, bottom = 4.dp).semantics { heading() },
    )
}

@Composable
private fun ItemRow(
    item: Upcoming,
    account: String?,
    enabled: Boolean,
    onMark: () -> Unit,
    onSkip: () -> Unit,
    onUnskip: () -> Unit,
) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val note = when {
        item.skipped -> stringResource(R.string.upcoming_skipped)
        item.isLate -> stringResource(R.string.upcoming_late, dayShort(item.due))
        else -> item.detail
    }
    val tags = listOfNotNull(stringResource(R.string.upcoming_estimate).takeIf { item.isEstimate }, account)
    val spoken = stringResource(
        if (item.amount > 0) R.string.upcoming_amount_in else R.string.upcoming_amount_out,
        money(abs(item.amount)),
    )
    Column(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // Read as one sentence by TalkBack: name, how much and which way, then the note.
        val description = listOf(item.name, spoken, note).plus(tags).filter { it.isNotEmpty() }.joinToString(". ")
        Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = description }) {
            Column(Modifier.weight(1f)) {
                Text(
                    item.name,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                    color = if (item.skipped) muted else MaterialTheme.colorScheme.onSurface,
                )
                if (note.isNotEmpty()) {
                    Text(
                        note,
                        style = MaterialTheme.typography.bodyMedium,
                        color = if (item.isLate && !item.skipped) MaterialTheme.colorScheme.error else muted,
                    )
                }
                if (tags.isNotEmpty()) {
                    Text(tags.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = muted)
                }
            }
            Spacer(Modifier.width(12.dp))
            Text(
                money(item.amount, sign = true),
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.SemiBold,
                color = if (item.skipped) muted else MaterialTheme.colorScheme.onSurface,
                // Struck through when skipped: it's no longer in the balances.
                textDecoration = if (item.skipped) TextDecoration.LineThrough else null,
            )
        }
        if (item.skipped || item.canMark) {
            FlowRow(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (item.skipped) {
                    val spoken = stringResource(R.string.upcoming_dont_skip_spoken, item.name)
                    TextButton(onClick = onUnskip, enabled = enabled, modifier = Modifier.labelled("unskip", item, spoken)) {
                        Text(stringResource(R.string.upcoming_dont_skip))
                    }
                } else {
                    if (item.canSkip) {
                        val spoken = stringResource(R.string.upcoming_skip_one_spoken, item.name)
                        TextButton(onClick = onSkip, enabled = enabled, modifier = Modifier.labelled("skip", item, spoken)) {
                            Text(stringResource(R.string.upcoming_skip_one))
                        }
                    }
                    val verb = item.verb ?: stringResource(R.string.upcoming_verb_paid)
                    val spoken = stringResource(R.string.upcoming_mark_as_spoken, item.name, verb)
                    FilledTonalButton(onClick = onMark, enabled = enabled, modifier = Modifier.labelled("mark", item, spoken)) {
                        Text(stringResource(R.string.upcoming_mark_as, verb))
                    }
                }
            }
        }
    }
}

/** A row's button: named with the item for TalkBack, and tagged "<action>:<id>" for the tests. */
private fun Modifier.labelled(action: String, item: Upcoming, spoken: String) =
    testTag("$action:${item.id}").semantics { contentDescription = spoken }

/**
 * The Mac's banner for a one-tap mark: "Marked Rent as paid: −$1,500.00 from Chequing today."
 * The account is named whichever it is, as the Mac does.
 */
private fun markedText(context: android.content.Context, item: Upcoming, result: JSONObject, shown: ComingUp): String {
    val amount = abs(result.optLong("amount", item.amount))
    val signed = if (item.amount > 0) amount else -amount
    val account = shown.accounts[item.accountID].orEmpty()
    val where = context.getString(if (item.amount > 0) R.string.upcoming_into_account else R.string.upcoming_from_account, account)
    val date = result.optString("date").ifEmpty { null }?.let(LocalDate::parse) ?: shown.today
    val day = when (date) {
        shown.today -> context.getString(R.string.upcoming_today).lowercase()
        shown.today.minusDays(1) -> context.getString(R.string.upcoming_yesterday).lowercase()
        else -> context.getString(R.string.upcoming_on_day, dayShort(date))
    }
    return context.getString(R.string.upcoming_marked_one, item.name, item.verb ?: context.getString(R.string.upcoming_verb_paid),
        money(signed, sign = true), where, day)
}

private val WEEKDAYS = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
private val MONTHS = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

/** "Tue Dec 15", as the Mac's `Day.short`. */
private fun dayShort(day: LocalDate): String =
    "${WEEKDAYS[day.dayOfWeek.value - 1]} ${MONTHS[day.monthValue - 1]} ${day.dayOfMonth}"

/** "$1,234.56", "−$40.00", and with `sign` "+$2,000.00", as the Mac's `Money.format`. */
private fun money(cents: Long, sign: Boolean = false): String {
    val format = NumberFormat.getNumberInstance(Locale.US).apply {
        minimumFractionDigits = 2
        maximumFractionDigits = 2
    }
    val body = format.format(abs(cents) / 100.0)
    return when {
        cents < 0 -> "−$$body"
        sign && cents > 0 -> "+$$body"
        else -> "$$body"
    }
}
