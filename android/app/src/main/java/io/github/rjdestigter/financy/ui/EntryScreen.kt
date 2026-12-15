package io.github.rjdestigter.financy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuAnchorType
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.rjdestigter.financy.AppState
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.R
import io.github.rjdestigter.financy.engine.Answer
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Locale
import kotlin.math.abs
import org.json.JSONObject

/** What the add button opens. */
enum class EntryForm { Transaction, Receipt }

/** What a form did: the sentence for the snackbar and the token its Undo sends. Null when there's nothing to say. */
data class EntryDone(val message: String, val undo: String?)

/** The forms' plain logic: amounts as typed, and the receipt's add-up rule. No Android in here, so it's unit tested. */
object EntryWords {
    private val typed = Regex("""\d{1,9}(\.\d{0,2})?|\.\d{1,2}""")

    /** "12", "12.5", "1,234.56" or "$12.34" in cents; null for anything else, more than two decimals included. */
    fun cents(text: String): Long? {
        val t = text.trim().removePrefix("$").replace(",", "").trim()
        if (!typed.matches(t)) return null
        val whole = t.substringBefore('.').ifEmpty { "0" }.toLong()
        val part = t.substringAfter('.', "").padEnd(2, '0').toLong()
        return whole * CENTS_PER_DOLLAR + part
    }

    /** The receipt's lines as typed: a discount or coupon counts against the total. */
    data class Line(val amount: String, val discount: Boolean)

    sealed interface Sum {
        /** Something isn't typed yet, or isn't an amount. */
        data object Incomplete : Sum
        data class Of(val lines: Long, val total: Long) : Sum {
            val addsUp: Boolean get() = lines == total
        }
    }

    /** The engine's rule for a receipt: lines plus taxes equal the total, to the cent. */
    fun sum(lines: List<Line>, taxes: List<String>, total: String): Sum {
        val amounts = lines.map { line -> cents(line.amount)?.let { if (line.discount) -it else it } }
        val taxed = taxes.filter { it.isNotBlank() }.map(::cents)
        val whole = cents(total)
        if (whole == null || amounts.isEmpty() || amounts.any { it == null } || taxed.any { it == null }) return Sum.Incomplete
        return Sum.Of(amounts.sumOf { it!! } + taxed.sumOf { it!! }, whole)
    }

    /** "$1,234.56", "−$40.00", and with `sign` "+$2,000.00", as the Mac's `Money.format`. */
    fun money(cents: Long, sign: Boolean = false): String {
        val format = NumberFormat.getNumberInstance(Locale.US).apply {
            minimumFractionDigits = 2
            maximumFractionDigits = 2
        }
        val body = format.format(abs(cents) / CENTS_PER_DOLLAR.toDouble())
        return when {
            cents < 0 -> "−$$body"
            sign && cents > 0 -> "+$$body"
            else -> "$$body"
        }
    }

    private val WEEKDAYS = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
    private val MONTHS = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

    /** "Tue Dec 15, 2026". */
    fun day(day: LocalDate): String =
        "${WEEKDAYS[day.dayOfWeek.value - 1]} ${MONTHS[day.monthValue - 1]} ${day.dayOfMonth}, ${day.year}"

    /** Dollars for the receipt file: exact, from cents. */
    fun dollars(cents: Long): java.math.BigDecimal = java.math.BigDecimal.valueOf(cents, 2)

    const val CENTS_PER_DOLLAR = 100L
}

/** What the forms pick from: the engine's `context` (docs/android.md › Reading). */
data class EntryContext(val today: LocalDate, val accounts: List<Account>, val categories: List<Category>) {
    data class Account(val id: String, val name: String, val kind: String, val takesEntries: Boolean)
    data class Category(val id: String, val path: String)

    /** Accounts `record` takes: not the mortgage. */
    val entryAccounts: List<Account> get() = accounts.filter { it.takesEntries }

    /** The first chequing account, as the Mac's sheet starts on. */
    val firstAccount: Account? get() = entryAccounts.firstOrNull { it.kind == "chequing" } ?: entryAccounts.firstOrNull()

    fun name(id: String?): String = accounts.firstOrNull { it.id == id }?.name.orEmpty()

    companion object {
        fun of(result: JSONObject): EntryContext {
            val accounts = result.getJSONArray("accounts")
            val categories = result.getJSONArray("categories")
            return EntryContext(
                today = LocalDate.parse(result.getString("today")),
                accounts = (0 until accounts.length()).map(accounts::getJSONObject).map {
                    Account(it.getString("id"), it.getString("name"), it.getString("kind"), it.optBoolean("takesEntries"))
                },
                categories = (0 until categories.length()).map(categories::getJSONObject)
                    .filterNot { it.optBoolean("archived") }
                    .map { Category(it.getString("id"), it.getString("path")) },
            )
        }
    }
}

/**
 * Reads what the form picks from, and sends its change through the model, so a shared file is saved by the Mac's rule.
 * `onDone` gets null when the save opened a newer file instead: its notice says what happened.
 */
internal class EntrySender(private val model: HouseholdModel, private val household: Household) {
    var waiting by mutableStateOf(false)
        private set

    fun send(request: JSONObject, onRefused: (String) -> Unit, onDone: (JSONObject?) -> Unit) {
        waiting = true
        model.change(request) { answer ->
            waiting = false
            when {
                model.state.value.household?.session != household.session -> onDone(null)
                answer is Answer.Refused -> onRefused(answer.message)
                answer is Answer.Ok -> onDone(answer.result)
            }
        }
    }

    /** The model's step ended without an answer (the file out of reach): its notice says why; the form can try again. */
    fun stepEnded() {
        waiting = false
    }
}

/** Record a transaction: the Mac's "Record a transaction" sheet, for something that's already happened. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun EntryScreen(model: HouseholdModel, household: Household, notice: @Composable () -> Unit, onClose: () -> Unit,
                onDone: (EntryDone?) -> Unit) {
    val context = LocalContext.current
    val sender = remember(household.session) { EntrySender(model, household) }
    val shown = rememberEntryContext(model, household)

    var kind by rememberSaveable { mutableStateOf("spending") }
    var amount by rememberSaveable { mutableStateOf("") }
    var date by rememberSaveable { mutableStateOf<String?>(null) }
    var account by rememberSaveable { mutableStateOf<String?>(null) }
    var toAccount by rememberSaveable { mutableStateOf<String?>(null) }
    var category by rememberSaveable { mutableStateOf<String?>(null) }
    var payee by rememberSaveable { mutableStateOf("") }
    var memo by rememberSaveable { mutableStateOf("") }
    var refused by rememberSaveable { mutableStateOf<String?>(null) }

    val ctx = shown
    val day = date?.let(LocalDate::parse) ?: ctx?.today
    val from = account ?: ctx?.firstAccount?.id
    val cents = EntryWords.cents(amount)
    val transfer = kind == "transfer"
    val valid = ctx != null && day != null && from != null && cents != null && cents > 0 && day <= ctx.today &&
        (!transfer || (toAccount != null && toAccount != from))

    fun record() {
        if (!valid || ctx == null || day == null || from == null || cents == null) return
        refused = null
        val request = JSONObject().put("call", "record").put("kind", kind).put("accountID", from)
            .put("amount", cents).put("date", day.toString()).put("payee", payee.trim()).put("memo", memo.trim())
        if (transfer) request.put("toAccountID", toAccount) else category?.let { request.put("categoryID", it) }
        sender.send(request, onRefused = { refused = it }) { result ->
            onDone(result?.let { recordedText(context, kind, payee.trim(), cents, ctx.name(from), ctx.name(toAccount), it) })
        }
    }

    EntryStepEnded(model, sender)
    EntryFrame(
        title = stringResource(R.string.entry_title),
        subtitle = stringResource(R.string.entry_subtitle),
        action = stringResource(R.string.entry_record),
        enabled = valid && !sender.waiting,
        loading = ctx == null,
        notice = notice,
        onClose = onClose,
        onAction = ::record,
    ) {
        if (ctx == null || day == null) return@EntryFrame
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for ((value, label) in listOf(
                "spending" to R.string.entry_kind_spending,
                "income" to R.string.entry_kind_income,
                "transfer" to R.string.entry_kind_transfer,
            )) {
                FilterChip(selected = kind == value, onClick = { kind = value }, label = { Text(stringResource(label)) },
                    modifier = Modifier.testTag("kind:$value"))
            }
        }
        EntryAmountField(stringResource(R.string.entry_amount), amount, { amount = it }, "entryAmount")
        EntryDateField(day, ctx.today) { date = it.toString() }
        val fromLabel = when (kind) {
            "transfer" -> R.string.entry_from
            "income" -> R.string.entry_into
            else -> R.string.entry_paid_from
        }
        EntryPicker(stringResource(fromLabel), ctx.entryAccounts.map { it.id to it.name }, from, "entryAccount") { account = it }
        if (transfer) {
            val others = ctx.entryAccounts.filter { it.id != from }.map { it.id to it.name }
            EntryPicker(stringResource(R.string.entry_to), others, toAccount.takeIf { it != from }, "entryTo",
                none = stringResource(R.string.entry_choose)) { toAccount = it }
        } else {
            EntryPicker(stringResource(R.string.entry_category), ctx.categories.map { it.id to it.path }, category,
                "entryCategory", none = stringResource(R.string.entry_none)) { category = it }
        }
        val placeholder = when (kind) {
            "transfer" -> R.string.entry_payee_transfer
            "income" -> R.string.entry_payee_income
            else -> R.string.entry_payee_spending
        }
        EntryTextField(stringResource(R.string.entry_payee), payee, { payee = it }, stringResource(placeholder), "entryPayee")
        EntryTextField(stringResource(R.string.entry_note), memo, { memo = it }, stringResource(R.string.entry_optional), "entryNote")
        refused?.let { EntryProblem(it) }
    }
}

/** "Recorded Costco: −$42.50 from Everyday Chequing.", in the words of Coming up's banner. */
private fun recordedText(
    context: android.content.Context,
    kind: String,
    payee: String,
    cents: Long,
    from: String,
    to: String,
    result: JSONObject,
): EntryDone {
    val money = when (kind) {
        "income" -> EntryWords.money(cents, sign = true)
        "transfer" -> EntryWords.money(cents)
        else -> EntryWords.money(-cents)
    }
    val message = when {
        kind == "transfer" && payee.isEmpty() -> context.getString(R.string.entry_recorded_transfer_unnamed, money, from, to)
        kind == "transfer" -> context.getString(R.string.entry_recorded_transfer, payee, money, from, to)
        kind == "income" && payee.isEmpty() -> context.getString(R.string.entry_recorded_in_unnamed, money, from)
        kind == "income" -> context.getString(R.string.entry_recorded_in, payee, money, from)
        payee.isEmpty() -> context.getString(R.string.entry_recorded_out_unnamed, money, from)
        else -> context.getString(R.string.entry_recorded_out, payee, money, from)
    }
    return EntryDone(message, result.optString("undo").ifEmpty { null })
}

/** The engine's `context` for this household, read once. */
@Composable
internal fun rememberEntryContext(model: HouseholdModel, household: Household): EntryContext? {
    var shown by remember(household.session) { mutableStateOf<EntryContext?>(null) }
    LaunchedEffect(household.session) {
        model.read(JSONObject().put("call", "context")) { answer ->
            if (answer is Answer.Ok) shown = EntryContext.of(answer.result)
        }
    }
    return shown
}

/** When the model's step ends without an answer, the form takes taps again. */
@Composable
internal fun EntryStepEnded(model: HouseholdModel, sender: EntrySender) {
    val state: AppState by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(state.opening) {
        if (!state.opening && sender.waiting) sender.stepEnded()
    }
}

/**
 * A form over the whole screen: Close and its action at the top, the title as a heading in the scrolling content, so
 * nothing is cut off at the largest font size.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EntryFrame(
    title: String,
    subtitle: String,
    action: String,
    enabled: Boolean,
    loading: Boolean,
    notice: @Composable () -> Unit,
    onClose: () -> Unit,
    onAction: () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    BackHandler(onBack = onClose)
    Scaffold(
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onClose, modifier = Modifier.testTag("entryClose")) {
                        Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.entry_close))
                    }
                },
                actions = {
                    TextButton(onClick = onAction, enabled = enabled, modifier = Modifier.testTag("entryAction")) {
                        Text(action)
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            notice()
            Text(title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
            Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (loading) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            } else {
                content()
            }
        }
    }
}

/** An amount as typed, with a plain note when it isn't one. */
@Composable
internal fun EntryAmountField(label: String, value: String, onChange: (String) -> Unit, tag: String,
                              modifier: Modifier = Modifier.fillMaxWidth()) {
    val wrong = value.isNotBlank() && EntryWords.cents(value) == null
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        prefix = { Text("$") },
        singleLine = true,
        isError = wrong,
        supportingText = if (wrong) ({ Text(stringResource(R.string.entry_amount_wrong)) }) else null,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
        modifier = modifier.testTag(tag),
    )
}

@Composable
internal fun EntryTextField(label: String, value: String, onChange: (String) -> Unit, placeholder: String?, tag: String,
                            modifier: Modifier = Modifier.fillMaxWidth()) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = true,
        modifier = modifier.testTag(tag),
    )
}

/** The day, picked from a calendar that stops at today: something coming up belongs in Scheduled on the Mac. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EntryDateField(day: LocalDate, today: LocalDate, onPick: (LocalDate) -> Unit) {
    var open by remember { mutableStateOf(false) }
    // A tap anywhere on the field opens the calendar, not only on its icon.
    val presses = remember { MutableInteractionSource() }
    LaunchedEffect(presses) {
        presses.interactions.collect { if (it is PressInteraction.Release) open = true }
    }
    OutlinedTextField(
        value = EntryWords.day(day),
        interactionSource = presses,
        onValueChange = {},
        readOnly = true,
        label = { Text(stringResource(R.string.entry_date)) },
        trailingIcon = {
            IconButton(onClick = { open = true }, modifier = Modifier.testTag("entryDatePick")) {
                Icon(Icons.Filled.DateRange, contentDescription = stringResource(R.string.entry_pick_date))
            }
        },
        singleLine = true,
        modifier = Modifier.fillMaxWidth().testTag("entryDate"),
    )
    if (!open) return
    val last = today.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val state = rememberDatePickerState(
        initialSelectedDateMillis = day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(),
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis <= last
            override fun isSelectableYear(year: Int) = year <= today.year
        },
    )
    DatePickerDialog(
        onDismissRequest = { open = false },
        confirmButton = {
            TextButton(onClick = {
                state.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
                open = false
            }) { Text(stringResource(R.string.ok)) }
        },
        dismissButton = { TextButton(onClick = { open = false }) { Text(stringResource(R.string.entry_cancel)) } },
    ) { DatePicker(state) }
}

/** A choice from a list (accounts, categories), with an optional "None" first. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EntryPicker(
    label: String,
    options: List<Pair<String, String>>,
    selected: String?,
    tag: String,
    modifier: Modifier = Modifier.fillMaxWidth(),
    none: String? = null,
    onPick: (String?) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    val shown = options.firstOrNull { it.first == selected }?.second ?: none.orEmpty()
    ExposedDropdownMenuBox(expanded = open, onExpandedChange = { open = it }, modifier = modifier) {
        OutlinedTextField(
            value = shown,
            onValueChange = {},
            readOnly = true,
            label = { Text(label) },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = open) },
            modifier = Modifier.fillMaxWidth().menuAnchor(MenuAnchorType.PrimaryNotEditable).testTag(tag),
        )
        ExposedDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            val all = if (none != null) listOf<Pair<String?, String>>(null to none) + options else options
            for ((id, name) in all) {
                DropdownMenuItem(
                    text = { Text(name) },
                    onClick = {
                        open = false
                        onPick(id)
                    },
                    contentPadding = ExposedDropdownMenuDefaults.ItemContentPadding,
                )
            }
        }
    }
}

/** The engine's refusal, in its own words. */
@Composable
internal fun EntryProblem(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.error,
        modifier = Modifier.testTag("entryProblem"),
    )
}
