package io.github.rjdestigter.financy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.R
import io.github.rjdestigter.financy.engine.Answer
import io.github.rjdestigter.financy.engine.Engine
import io.github.rjdestigter.financy.engine.NativeEngine
import io.github.rjdestigter.financy.ui.OverviewWords.mediumDay
import io.github.rjdestigter.financy.ui.OverviewWords.money
import io.github.rjdestigter.financy.ui.OverviewWords.shortDay
import io.github.rjdestigter.financy.ui.OverviewWords.spokenMoney
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject

/** The Overview screen's figures, from the bridge's `overview` and `context` calls. Money is whole cents. */
data class Overview(
    val today: LocalDate,
    val cashOnHand: Long,
    /** Positive. */
    val cardsOwed: Long,
    val nextPay: NextPay?,
    val lookAheadDays: Int,
    /** The main chequing account, as the Mac's Overview follows it; null without one. */
    val main: AccountLine?,
    val low: LowPoint?,
    /** The first day within the look-ahead days the main account goes below $0. */
    val belowZero: LocalDate?,
    val accounts: List<AccountLine>,
) {
    data class NextPay(val date: LocalDate, val amount: Long)
    data class LowPoint(val date: LocalDate, val balance: Long, val alert: Long?, val belowAlert: Boolean)
    data class AccountLine(val id: String, val name: String, val balance: Long)

    /** Below $0 later on, as the Mac warns about it: a low point today already shows as the figure itself. */
    val goesBelowZero: LocalDate? get() = belowZero?.takeIf { it > today }
    /** Under the alert, or below $0 at any point (today included), as the Mac colours its low point. */
    val isWarning: Boolean get() = low?.belowAlert == true || (low?.balance ?: 0) < 0 || belowZero != null

    companion object {
        fun from(overview: JSONObject, context: JSONObject): Overview {
            val accounts = context.getJSONArray("accounts").let { list ->
                (0 until list.length()).map { list.getJSONObject(it) }
            }
            val lines = accounts.map { AccountLine(it.getString("id"), it.getString("name"), it.getLong("balance")) }
            val low = overview.optJSONObject("lowPoint")
            val main = low?.getString("accountID")?.let { id -> lines.firstOrNull { it.id == id } }
                ?: accounts.firstOrNull { it.getString("kind") == "chequing" }?.let { a -> lines.first { it.id == a.getString("id") } }
            return Overview(
                today = LocalDate.parse(overview.getString("today")),
                cashOnHand = overview.getLong("cashOnHand"),
                cardsOwed = overview.getLong("cardsOwed"),
                nextPay = overview.optJSONObject("nextPay")?.let {
                    NextPay(LocalDate.parse(it.getString("date")), it.getLong("amount"))
                },
                lookAheadDays = overview.getInt("lookAheadDays"),
                main = main,
                low = low?.let {
                    LowPoint(
                        date = LocalDate.parse(it.getString("date")),
                        balance = it.getLong("balance"),
                        alert = if (it.has("alert")) it.getLong("alert") else null,
                        belowAlert = it.optBoolean("belowAlert"),
                    )
                },
                belowZero = overview.optString("belowZero").takeIf { it.isNotEmpty() }?.let(LocalDate::parse),
                accounts = lines,
            )
        }

        /** Both calls on one session; the first refusal, if any, or `Unreadable` for an answer missing a field. */
        fun read(engine: Engine, session: Long, today: LocalDate): Result {
            val day = today.toString()
            val overview = engine.call(session, JSONObject().put("call", "overview").put("today", day))
            if (overview is Answer.Refused) return Result.Refused(overview.message)
            val context = engine.call(session, JSONObject().put("call", "context").put("today", day))
            if (context is Answer.Refused) return Result.Refused(context.message)
            return try {
                Result.Shown(from((overview as Answer.Ok).result, (context as Answer.Ok).result))
            } catch (e: JSONException) {
                Result.Unreadable
            } catch (e: DateTimeParseException) {
                Result.Unreadable
            }
        }
    }

    sealed interface Result {
        data class Shown(val overview: Overview) : Result
        data class Refused(val message: String) : Result
        data object Unreadable : Result
    }
}

/** Cash on hand, cards owed, next pay and the main account's low point; tapping an account opens its cash flow. */
@Composable
fun OverviewScreen(household: Household, onOpenAccount: (accountID: String) -> Unit, engine: Engine = NativeEngine) {
    var result by remember(household.session) { mutableStateOf<Overview.Result?>(null) }
    // Read again each time the app comes back, so a new day or a change made on another tab shows.
    var reads by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(household.session) {
        reads++
        onPauseOrDispose { }
    }
    LaunchedEffect(household.session, reads) {
        if (reads == 0) return@LaunchedEffect
        result = withContext(Dispatchers.IO) { Overview.read(engine, household.session, LocalDate.now()) }
    }
    when (val r = result) {
        null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        is Overview.Result.Refused -> Text(r.message, style = MaterialTheme.typography.bodyLarge)
        Overview.Result.Unreadable -> Text(stringResource(R.string.engine_broken), style = MaterialTheme.typography.bodyLarge)
        is Overview.Result.Shown -> OverviewContent(r.overview, onOpenAccount)
    }
}

@Composable
fun OverviewContent(overview: Overview, onOpenAccount: (accountID: String) -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        val main = overview.main
        if (main == null) {
            Text(
                stringResource(R.string.overview_no_chequing),
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            LowPointCard(overview, main, onOpen = { onOpenAccount(main.id) })
        }
        Glance(overview)
        Accounts(overview.accounts, onOpenAccount)
    }
}

/** The main account's lowest balance in the look-ahead days, with a plain warning when it heads below its alert or $0. */
@Composable
private fun LowPointCard(overview: Overview, main: Overview.AccountLine, onOpen: () -> Unit) {
    val warning = overview.isWarning
    val colors = if (warning) {
        CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.errorContainer,
            contentColor = MaterialTheme.colorScheme.onErrorContainer,
        )
    } else {
        CardDefaults.cardColors()
    }
    Card(Modifier.fillMaxWidth(), colors = colors) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                stringResource(R.string.overview_low_title, main.name, overview.lookAheadDays),
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.semantics { heading() },
            )
            val low = overview.low
            if (low != null) {
                val day = if (low.date == overview.today) {
                    stringResource(R.string.overview_today_lower)
                } else {
                    stringResource(R.string.overview_on_day, shortDay(low.date))
                }
                Text(
                    "${money(low.balance)} $day",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.semantics { contentDescription = "${spokenMoney(low.balance)} $day" },
                )
                val alert = low.alert
                if (alert != null) {
                    val line = if (low.balance < alert) {
                        stringResource(R.string.overview_under_alert, money(alert - low.balance), money(alert))
                    } else {
                        stringResource(R.string.overview_above_alert, money(low.balance - alert), money(alert))
                    }
                    if (low.belowAlert) WarningLine(line) else Text(line, style = MaterialTheme.typography.bodyMedium)
                }
            }
            overview.goesBelowZero?.let {
                WarningLine(stringResource(R.string.overview_below_zero, mediumDay(it)))
            }
            TextButton(onClick = onOpen, modifier = Modifier.align(Alignment.End)) {
                Text(stringResource(R.string.overview_open_cash_flow))
            }
        }
    }
}

@Composable
private fun WarningLine(text: String) {
    val warning = stringResource(R.string.overview_warning)
    Row(
        Modifier.semantics(mergeDescendants = true) { contentDescription = "$warning. $text" },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Filled.Warning, contentDescription = null, modifier = Modifier.padding(top = 2.dp).size(18.dp))
        Text(text, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun Glance(overview: Overview) {
    Section(stringResource(R.string.overview_glance)) {
        Figure(stringResource(R.string.overview_cash_on_hand), overview.cashOnHand)
        HorizontalDivider()
        Figure(
            stringResource(R.string.overview_cards_owed),
            overview.cardsOwed,
            note = stringResource(R.string.overview_paid_from, overview.main?.name ?: stringResource(R.string.overview_chequing)),
        )
        HorizontalDivider()
        val pay = overview.nextPay
        if (pay == null) {
            Line(stringResource(R.string.overview_no_pay), value = null, spokenValue = null)
        } else {
            Line(
                stringResource(R.string.overview_next_pay, relativeDay(pay.date, overview.today)),
                value = money(pay.amount, sign = true),
                spokenValue = spokenMoney(pay.amount),
                valueColor = MaterialTheme.colorScheme.primary,
            )
        }
    }
}

@Composable
private fun Accounts(accounts: List<Overview.AccountLine>, onOpenAccount: (accountID: String) -> Unit) {
    if (accounts.isEmpty()) return
    val open = stringResource(R.string.overview_open_account)
    Section(stringResource(R.string.overview_accounts)) {
        accounts.forEachIndexed { i, account ->
            if (i > 0) HorizontalDivider()
            Line(
                account.name,
                value = money(account.balance),
                spokenValue = spokenMoney(account.balance),
                modifier = Modifier.clickable(onClickLabel = open, role = Role.Button) { onOpenAccount(account.id) },
            )
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(
            title,
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.semantics { heading() }.padding(bottom = 4.dp),
        )
        Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) { content() } }
    }
}

@Composable
private fun Figure(label: String, amount: Long, note: String? = null) =
    Line(label, value = money(amount), spokenValue = spokenMoney(amount), note = note)

/** A label and its value on one line; the label wraps first at large font sizes. Read as one item by TalkBack. */
@Composable
private fun Line(
    label: String,
    value: String?,
    spokenValue: String?,
    note: String? = null,
    valueColor: Color = Color.Unspecified,
    modifier: Modifier = Modifier,
) {
    val spoken = listOfNotNull(label, spokenValue, note).joinToString(", ")
    Row(
        modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 10.dp)
            .semantics(mergeDescendants = true) { contentDescription = spoken },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(label, style = MaterialTheme.typography.bodyLarge)
            if (note != null) {
                Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (value != null) {
            Text(
                value,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.SemiBold,
                color = valueColor,
                textAlign = TextAlign.End,
            )
        }
    }
}

/** Words, as the Mac says them (Money.format without decimals, Day.short and Day.medium). */
object OverviewWords {
    private val wholeDollars = DecimalFormat("#,##0", DecimalFormatSymbols(Locale.US))
    private val short = DateTimeFormatter.ofPattern("EEE MMM d", Locale.US)
    private val medium = DateTimeFormatter.ofPattern("MMM d, yyyy", Locale.US)

    /** "$1,234", "−$310", or "+$2,400" with `sign`: whole dollars, rounded as the Mac rounds them. */
    fun money(cents: Long, sign: Boolean = false): String {
        val dollars = BigDecimal.valueOf(cents).abs().movePointLeft(2).setScale(0, RoundingMode.HALF_EVEN)
        val body = wholeDollars.format(dollars)
        return when {
            cents < 0 -> "\u2212$$body"
            sign && cents > 0 -> "+$$body"
            else -> "$$body"
        }
    }

    /** "minus $310" for TalkBack, which may skip the minus sign. */
    fun spokenMoney(cents: Long): String = if (cents < 0) "minus ${money(-cents)}" else money(cents)

    /** "Tue Dec 15" */
    fun shortDay(day: LocalDate): String = short.format(day)

    /** "Dec 15, 2026" */
    fun mediumDay(day: LocalDate): String = medium.format(day)
}

@Composable
private fun relativeDay(day: LocalDate, today: LocalDate): String = when (ChronoUnit.DAYS.between(today, day)) {
    0L -> stringResource(R.string.overview_today)
    1L -> stringResource(R.string.overview_tomorrow)
    else -> shortDay(day)
}
