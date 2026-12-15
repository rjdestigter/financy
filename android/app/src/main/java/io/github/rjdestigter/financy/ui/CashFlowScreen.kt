package io.github.rjdestigter.financy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuAnchorType
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.R
import io.github.rjdestigter.financy.engine.Answer
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs
import org.json.JSONObject

/** The Cash flow screen's data, read from the bridge's `context` and `ledger` answers, and what the screen works out. */
internal object CashFlow {
    /** As far back and ahead as the Mac's Cash flow shows at first. */
    const val DAYS_BACK = 30L
    const val DAYS_AHEAD = 60L

    data class Account(val id: String, val name: String, val kind: String, val balance: Long) {
        /** Money you can spend: its balance going below zero is a warning, as on the Mac (`AccountKind.isCash`). */
        val isCash: Boolean get() = kind == "chequing" || kind == "savings" || kind == "cash"
    }

    data class Row(
        val id: String,
        val date: LocalDate,
        val name: String,
        val detail: String,
        val amount: Long,
        val balance: Long?,
        val isRecorded: Boolean,
        val isTransfer: Boolean,
        val skipped: Boolean,
    )

    data class Ledger(val today: LocalDate, val through: LocalDate, val rows: List<Row>)

    /** A balance on a day: the chart's points, and the figures above it. */
    data class Point(val date: LocalDate, val balance: Long)

    /** The accounts Cash flow picks from: as on the Mac, every one but the mortgage, whose payments are marked paid. */
    fun accounts(context: JSONObject): List<Account> {
        val list = context.getJSONArray("accounts")
        return (0 until list.length()).map { list.getJSONObject(it) }.filter { it.getString("kind") != "mortgage" }.map {
            Account(it.getString("id"), it.getString("name"), it.getString("kind"), it.getLong("balance"))
        }
    }

    /** The account shown when none is asked for: the first chequing account, as the Mac starts on. */
    fun firstAccount(accounts: List<Account>): Account? = accounts.firstOrNull { it.kind == "chequing" } ?: accounts.firstOrNull()

    fun ledger(today: LocalDate, result: JSONObject): Ledger {
        val list = result.getJSONArray("rows")
        val rows = (0 until list.length()).map { list.getJSONObject(it) }.map {
            Row(
                id = it.getString("id"),
                date = LocalDate.parse(it.getString("date")),
                name = it.getString("name"),
                detail = it.optString("detail"),
                amount = it.getLong("amount"),
                balance = if (it.isNull("balance")) null else it.getLong("balance"),
                isRecorded = it.has("transactionID"),
                isTransfer = it.optBoolean("isTransfer"),
                skipped = it.optBoolean("skipped"),
            )
        }
        val through = LocalDate.parse(result.getString("through")).coerceAtMost(LocalDate.parse(result.getString("forecastThrough")))
        return Ledger(today, through.coerceAtLeast(today), rows)
    }

    /** The balance at the end of each day a row has one, with today's balance on today: skipped rows move nothing. */
    fun points(ledger: Ledger, todayBalance: Long): List<Point> {
        val byDay = sortedMapOf<LocalDate, Long>()
        for (row in ledger.rows) if (!row.skipped) row.balance?.let { byDay[row.date] = it }
        byDay[ledger.today] = todayBalance
        return byDay.map { (date, balance) -> Point(date, balance) }
    }

    /** The lowest balance from today on, and its first day. */
    fun lowest(points: List<Point>, today: LocalDate): Point? = points.filter { it.date >= today }.minByOrNull { it.balance }

    /** The balance at the end of what's shown: the last point, held until the last day. */
    fun closing(points: List<Point>, through: LocalDate): Point? =
        points.lastOrNull { it.date <= through }?.let { Point(through, it.balance) }

    private val symbols = DecimalFormatSymbols(Locale.US)

    /** "$1,234.56", "−$45.20", or "+$45.20" with `sign`: the Mac's way of writing money. */
    fun money(cents: Long, sign: Boolean = false, decimals: Boolean = true): String {
        val body = DecimalFormat(if (decimals) "#,##0.00" else "#,##0", symbols).format(abs(cents) / 100.0)
        return when {
            cents < 0 -> "−$$body"
            sign && cents > 0 -> "+$$body"
            else -> "$$body"
        }
    }

    private val short = DateTimeFormatter.ofPattern("EEE MMM d", Locale.US)
    private val medium = DateTimeFormatter.ofPattern("MMM d, yyyy", Locale.US)

    /** "Mon Dec 7", as the Mac writes a row's day. */
    fun short(date: LocalDate): String = date.format(short)

    /** "Dec 7, 2026". */
    fun medium(date: LocalDate): String = date.format(medium)
}

/**
 * Cash flow for one account: its rows, recorded then expected, under a small chart of its balance. `account` is the
 * account to show (null for the first chequing account); Overview sets it to open the tab on a tapped account.
 */
@Composable
fun CashFlowScreen(model: HouseholdModel, household: Household, account: String?, onAccount: (String) -> Unit) {
    // Read again when the app comes back on a later day: balances and what's expected move with it.
    var resumedOn by remember { mutableStateOf(LocalDate.now()) }
    LifecycleResumeEffect(Unit) {
        resumedOn = LocalDate.now()
        onPauseOrDispose {}
    }
    var accounts by remember(household.session, resumedOn) { mutableStateOf<List<CashFlow.Account>?>(null) }
    var today by remember(household.session, resumedOn) { mutableStateOf<LocalDate?>(null) }
    var problem by remember(household.session, resumedOn) { mutableStateOf<String?>(null) }
    LaunchedEffect(household.session, resumedOn) {
        model.read(JSONObject().put("call", "context")) { answer ->
            when (answer) {
                is Answer.Ok -> {
                    today = LocalDate.parse(answer.result.getString("today"))
                    accounts = CashFlow.accounts(answer.result)
                }
                is Answer.Refused -> problem = answer.message
            }
        }
    }
    val list = accounts
    val day = today
    when {
        problem != null -> Centered(problem!!)
        list == null || day == null -> Centered(null)
        list.isEmpty() -> Centered(stringResource(R.string.cash_flow_no_accounts))
        else -> {
            val shown = list.firstOrNull { it.id == account } ?: CashFlow.firstAccount(list)!!
            AccountLedger(model, household, list, shown, day, onAccount)
        }
    }
}

@Composable
private fun AccountLedger(
    model: HouseholdModel,
    household: Household,
    accounts: List<CashFlow.Account>,
    account: CashFlow.Account,
    today: LocalDate,
    onAccount: (String) -> Unit,
) {
    var ledger by remember(household.session, account.id, today) { mutableStateOf<CashFlow.Ledger?>(null) }
    var problem by remember(household.session, account.id, today) { mutableStateOf<String?>(null) }
    LaunchedEffect(household.session, account.id, today) {
        val request = JSONObject().put("call", "ledger").put("account", account.id)
            .put("from", today.minusDays(CashFlow.DAYS_BACK).toString())
            .put("through", today.plusDays(CashFlow.DAYS_AHEAD).toString())
        model.read(request) { answer ->
            when (answer) {
                is Answer.Ok -> ledger = CashFlow.ledger(today, answer.result)
                is Answer.Refused -> problem = answer.message
            }
        }
    }
    val shown = ledger
    LazyColumn(
        Modifier.fillMaxSize().testTag("cashFlow"),
        contentPadding = PaddingValues(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        item { AccountPicker(accounts, account, onAccount) }
        when {
            problem != null -> item { Message(problem!!) }
            shown == null -> item { Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { CircularProgressIndicator() } }
            else -> {
                val points = CashFlow.points(shown, account.balance)
                item { Figures(account, shown, points) }
                item { BalanceChart(shown, points, account.isCash) }
                val recorded = shown.rows.filter { it.isRecorded }
                val expected = shown.rows.filter { !it.isRecorded }
                item { SectionTitle(stringResource(R.string.cash_flow_recorded)) }
                if (recorded.isEmpty()) {
                    item { Message(stringResource(R.string.cash_flow_nothing_recorded, account.name)) }
                }
                items(recorded, key = { "r" + it.id }) { LedgerRow(it, account.isCash) }
                item { TodayLine(today, account.balance) }
                item { SectionTitle(stringResource(R.string.cash_flow_expected)) }
                if (expected.isEmpty()) {
                    item { Message(stringResource(R.string.cash_flow_nothing_expected, account.name)) }
                }
                items(expected, key = { "e" + it.id }) { LedgerRow(it, account.isCash) }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AccountPicker(accounts: List<CashFlow.Account>, account: CashFlow.Account, onAccount: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(expanded = open, onExpandedChange = { open = it }) {
        OutlinedTextField(
            value = account.name,
            onValueChange = {},
            readOnly = true,
            label = { Text(stringResource(R.string.cash_flow_account)) },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = open) },
            modifier = Modifier.fillMaxWidth().menuAnchor(MenuAnchorType.PrimaryNotEditable).testTag("accountPicker"),
        )
        ExposedDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (a in accounts) {
                DropdownMenuItem(
                    text = { Text(a.name) },
                    onClick = {
                        open = false
                        onAccount(a.id)
                    },
                    contentPadding = ExposedDropdownMenuDefaults.ItemContentPadding,
                )
            }
        }
    }
}

/** Today's balance, the lowest ahead (for chequing and savings, as on the Mac), and the balance at the end. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Figures(account: CashFlow.Account, ledger: CashFlow.Ledger, points: List<CashFlow.Point>) {
    val low = CashFlow.lowest(points, ledger.today).takeIf { account.kind == "chequing" || account.kind == "savings" }
    val end = CashFlow.closing(points, ledger.through)
    val inDays = ChronoUnit.DAYS.between(ledger.today, ledger.through)
    FlowRow(
        Modifier.fillMaxWidth().padding(top = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(24.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Figure(stringResource(R.string.cash_flow_today), CashFlow.money(account.balance), null, false)
        if (low != null) {
            Figure(stringResource(R.string.cash_flow_lowest), CashFlow.money(low.balance, decimals = false),
                CashFlow.short(low.date), low.balance < 0)
        }
        if (end != null) {
            Figure(stringResource(R.string.cash_flow_in_days, inDays.toInt()), CashFlow.money(end.balance, decimals = false),
                CashFlow.medium(end.date), false)
        }
    }
}

@Composable
private fun Figure(label: String, value: String, note: String?, warn: Boolean) {
    Column(Modifier.semantics(mergeDescendants = true) {}) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.titleLarge,
            color = if (warn) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
        if (note != null) {
            Text(note, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The balance by day: solid through today, dashed for what's expected. TalkBack reads the figures it shows. */
@Composable
private fun BalanceChart(ledger: CashFlow.Ledger, points: List<CashFlow.Point>, isCash: Boolean) {
    if (points.size < 2) return
    val line = MaterialTheme.colorScheme.primary
    val guide = MaterialTheme.colorScheme.outlineVariant
    val below = MaterialTheme.colorScheme.error
    val low = CashFlow.lowest(points, ledger.today)
    val summary = chartSummary(ledger, points, low)
    Column {
        Canvas(
            Modifier.fillMaxWidth().height(140.dp).padding(top = 12.dp, bottom = 4.dp).testTag("balanceChart")
                .semantics { contentDescription = summary },
        ) {
            val first = points.first().date
            val last = maxOf(points.last().date, ledger.through)
            val span = ChronoUnit.DAYS.between(first, last).coerceAtLeast(1).toFloat()
            val top = maxOf(points.maxOf { it.balance }, 0L).toFloat()
            val bottom = minOf(points.minOf { it.balance }, 0L).toFloat()
            val range = (top - bottom).takeIf { it > 0f } ?: 1f
            fun x(date: LocalDate) = ChronoUnit.DAYS.between(first, date) / span * size.width
            fun y(balance: Long) = (top - balance) / range * size.height

            // Zero, in red when the balance goes below it; and today.
            drawLine(if (isCash && bottom < 0) below else guide, Offset(0f, y(0)), Offset(size.width, y(0)), strokeWidth = 2f)
            val todayX = x(ledger.today)
            drawLine(guide, Offset(todayX, 0f), Offset(todayX, size.height), strokeWidth = 2f)

            // A step for each change: a balance holds until the next row's day.
            fun path(from: List<CashFlow.Point>, until: LocalDate): Path = Path().apply {
                from.forEachIndexed { i, p ->
                    if (i == 0) {
                        moveTo(x(p.date), y(p.balance))
                    } else {
                        lineTo(x(p.date), y(from[i - 1].balance))
                        lineTo(x(p.date), y(p.balance))
                    }
                }
                lineTo(x(until), y(from.last().balance))
            }
            val past = points.filter { it.date <= ledger.today }
            val ahead = points.filter { it.date >= ledger.today }
            val stroke = 3.dp.toPx()
            if (past.isNotEmpty()) drawPath(path(past, ledger.today), line, style = Stroke(stroke))
            if (ahead.isNotEmpty()) {
                drawPath(path(ahead, last), line.copy(alpha = 0.7f),
                    style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(12f, 8f))))
            }
            if (low != null) {
                val dot = if (isCash && low.balance < 0) below else line
                drawCircle(dot, radius = 5.dp.toPx(), center = Offset(x(low.date), y(low.balance)))
            }
        }
        // The days the chart runs between; TalkBack has them in the summary.
        Row(Modifier.fillMaxWidth().clearAndSetSemantics {}, horizontalArrangement = Arrangement.SpaceBetween) {
            val style = MaterialTheme.typography.labelSmall
            val color = MaterialTheme.colorScheme.onSurfaceVariant
            Text(CashFlow.short(points.first().date), style = style, color = color)
            Text(CashFlow.short(maxOf(points.last().date, ledger.through)), style = style, color = color)
        }
    }
}

/** What the chart shows, in words: where it starts (when that's before today), today, the lowest ahead and the end. */
@Composable
private fun chartSummary(ledger: CashFlow.Ledger, points: List<CashFlow.Point>, low: CashFlow.Point?): String {
    val start = points.first()
    val end = CashFlow.closing(points, ledger.through) ?: points.last()
    val today = points.first { it.date == ledger.today }
    val ahead = stringResource(
        R.string.cash_flow_chart_ahead,
        CashFlow.money(today.balance),
        CashFlow.money(low?.balance ?: today.balance), CashFlow.medium(low?.date ?: ledger.today),
        CashFlow.money(end.balance), CashFlow.medium(end.date),
    )
    if (start.date == ledger.today) return stringResource(R.string.cash_flow_chart, ahead)
    return stringResource(R.string.cash_flow_chart_from, CashFlow.money(start.balance), CashFlow.medium(start.date), ahead)
}

@Composable
private fun LedgerRow(row: CashFlow.Row, isCash: Boolean) {
    val amount = if (row.amount < 0) {
        stringResource(R.string.cash_flow_out, CashFlow.money(-row.amount))
    } else {
        stringResource(R.string.cash_flow_in, CashFlow.money(row.amount))
    }
    val spoken = listOfNotNull(
        CashFlow.short(row.date),
        row.name,
        row.detail.takeIf { it.isNotEmpty() },
        amount,
        stringResource(R.string.cash_flow_skipped).takeIf { row.skipped },
        row.balance?.let { stringResource(R.string.cash_flow_balance_after, CashFlow.money(it)) },
    ).joinToString(", ")
    val faded = if (row.skipped) 0.6f else 1f
    val strike = if (row.skipped) TextDecoration.LineThrough else null
    Column {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(
            Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) { contentDescription = spoken },
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(row.name, style = MaterialTheme.typography.bodyLarge, textDecoration = strike,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = faded))
                val day = listOf(CashFlow.short(row.date)) + listOfNotNull(row.detail.takeIf { it.isNotEmpty() })
                Text(day.joinToString(" · "), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(
                    CashFlow.money(row.amount, sign = true),
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = if (row.isTransfer) FontWeight.Normal else FontWeight.SemiBold,
                    textDecoration = strike,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = faded),
                )
                val balance = row.balance
                if (balance != null) {
                    Text(
                        CashFlow.money(balance),
                        style = MaterialTheme.typography.bodySmall,
                        color = if (isCash && balance < 0) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

/** The line between what's happened and what's expected, as the Mac's "Today · Mon Dec 7". */
@Composable
private fun TodayLine(today: LocalDate, balance: Long) {
    val label = stringResource(R.string.cash_flow_today_line, CashFlow.short(today))
    val spoken = stringResource(R.string.cash_flow_today_spoken, CashFlow.money(balance))
    Row(
        Modifier.fillMaxWidth().padding(vertical = 12.dp).semantics(mergeDescendants = true) { contentDescription = spoken },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.primary.copy(alpha = 0.45f))
        Text(CashFlow.money(balance), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp).semantics { heading() })
}

@Composable
private fun Message(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(vertical = 8.dp))
}

/** A message in the middle of the tab, or a spinner while it loads. */
@Composable
private fun Centered(text: String?) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        if (text == null) {
            CircularProgressIndicator()
        } else {
            Text(text, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center)
        }
    }
}
