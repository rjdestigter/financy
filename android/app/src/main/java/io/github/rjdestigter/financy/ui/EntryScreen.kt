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
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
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
    /** Commas only between thousands, so "42,50" isn't read as $4,250.00. */
    private val typed = Regex("""(\d{1,3}(,\d{3}){1,2}|\d{1,9})(\.\d{0,2})?|\.\d{1,2}""")

    /** "12", "12.5", "1,234.56" or "$12.34" in cents; null for anything else, more than two decimals included. */
    fun cents(text: String): Long? {
        val typedText = text.trim().removePrefix("$").trim()
        if (!typed.matches(typedText)) return null
        val t = typedText.replace(",", "")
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

    /** "9:05", "14.05", or digits only as a number keypad types them: "905", "1405". */
    private val clock = Regex("""(\d{1,2})[:.]?(\d{2})""")

    /** A printed time, "9:05" or "1405", as the receipt file's 24-hour "09:05"; null when it isn't one. */
    fun time(text: String): String? {
        val (h, m) = clock.matchEntire(text.trim())?.destructured ?: return null
        if (h.toInt() > LAST_HOUR || m.toInt() > LAST_MINUTE) return null
        return "${h.padStart(2, '0')}:$m"
    }

    /** Dollars for the receipt file: exact, from cents. */
    fun dollars(cents: Long): java.math.BigDecimal = java.math.BigDecimal.valueOf(cents, 2)

    const val CENTS_PER_DOLLAR = 100L
    private const val LAST_HOUR = 23
    private const val LAST_MINUTE = 59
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

/** Record a transaction: the Mac's "Record a transaction" sheet, for something that's already happened. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun EntryScreen(model: HouseholdModel, entries: EntryModel, household: Household, notice: @Composable () -> Unit,
                onClose: () -> Unit) {
    val context = LocalContext.current.applicationContext
    val read = rememberEntryContext(model, household)
    val shown = read.context
    val saving = entries.saving.collectAsStateWithLifecycle().value?.session == household.session

    var kind by rememberSaveable { mutableStateOf("spending") }
    var amount by rememberSaveable { mutableStateOf("") }
    var date by rememberSaveable { mutableStateOf<String?>(null) }
    var account by rememberSaveable { mutableStateOf<String?>(null) }
    var toAccount by rememberSaveable { mutableStateOf<String?>(null) }
    var category by rememberSaveable { mutableStateOf<String?>(null) }
    var payee by rememberSaveable { mutableStateOf("") }
    var memo by rememberSaveable { mutableStateOf("") }

    val ctx = shown
    val day = date?.let(LocalDate::parse) ?: ctx?.today
    val from = account ?: ctx?.firstAccount?.id
    val cents = EntryWords.cents(amount)
    val transfer = kind == "transfer"
    val valid = ctx != null && day != null && from != null && cents != null && cents > 0 && day <= ctx.today &&
        (!transfer || (toAccount != null && toAccount != from))

    fun record() {
        if (!valid || ctx == null || day == null || from == null || cents == null) return
        val request = JSONObject().put("call", "record").put("kind", kind).put("accountID", from)
            .put("amount", cents).put("date", day.toString()).put("payee", payee.trim()).put("memo", memo.trim())
        if (transfer) request.put("toAccountID", toAccount) else category?.let { request.put("categoryID", it) }
        // The words are settled now, from what's sent: the form can still be edited while it saves.
        val message = recordedText(context, kind, payee.trim(), cents, ctx.name(from), ctx.name(toAccount))
        entries.send(model, EntryForm.Transaction, request) { EntryDone(message, it.optString("undo").ifEmpty { null }) }
    }

    EntryFrame(
        title = stringResource(R.string.entry_title),
        subtitle = stringResource(R.string.entry_subtitle),
        action = stringResource(R.string.entry_record),
        enabled = valid && !saving,
        saving = saving,
        refused = entries.refused.collectAsStateWithLifecycle().value ?: read.refused,
        loading = read.loading,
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
): String {
    val money = when (kind) {
        "income" -> EntryWords.money(cents, sign = true)
        "transfer" -> EntryWords.money(cents)
        else -> EntryWords.money(-cents)
    }
    return when {
        kind == "transfer" && payee.isEmpty() -> context.getString(R.string.entry_recorded_transfer_unnamed, money, from, to)
        kind == "transfer" -> context.getString(R.string.entry_recorded_transfer, payee, money, from, to)
        kind == "income" && payee.isEmpty() -> context.getString(R.string.entry_recorded_in_unnamed, money, from)
        kind == "income" -> context.getString(R.string.entry_recorded_in, payee, money, from)
        payee.isEmpty() -> context.getString(R.string.entry_recorded_out_unnamed, money, from)
        else -> context.getString(R.string.entry_recorded_out, payee, money, from)
    }
}

/** The engine's `context` for this household, read once: what the form picks from, or why it can't. */
internal data class EntryRead(val context: EntryContext? = null, val refused: String? = null) {
    val loading: Boolean get() = context == null && refused == null
}

@Composable
internal fun rememberEntryContext(model: HouseholdModel, household: Household): EntryRead {
    var read by remember(household.session) { mutableStateOf(EntryRead()) }
    LaunchedEffect(household.session) {
        model.read(JSONObject().put("call", "context")) { answer ->
            read = when (answer) {
                is Answer.Ok -> EntryRead(context = EntryContext.of(answer.result))
                is Answer.Refused -> EntryRead(refused = answer.message)
            }
        }
    }
    return read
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
    saving: Boolean,
    refused: String?,
    loading: Boolean,
    notice: @Composable () -> Unit,
    onClose: () -> Unit,
    onAction: () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    // While it saves, Back and Close wait: the save closes the form when it ends.
    BackHandler { if (!saving) onClose() }
    val scroll = rememberScrollState()
    // A refusal shows at the top, by the action, and the form scrolls up to it.
    LaunchedEffect(refused) { if (refused != null) scroll.animateScrollTo(0) }
    Scaffold(
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onClose, enabled = !saving, modifier = Modifier.testTag("entryClose")) {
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
            Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(scroll)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            notice()
            refused?.let { EntryProblem(it) }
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
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Assertive }.testTag("entryProblem"),
    )
}
