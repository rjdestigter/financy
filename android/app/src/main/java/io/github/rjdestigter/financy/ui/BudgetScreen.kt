package io.github.rjdestigter.financy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.rjdestigter.financy.engine.Answer
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeParseException
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import org.json.JSONException
import org.json.JSONObject

/** The bridge's `budget` answer (docs/android.md › Calls), money in cents. */
data class BudgetFigures(
    val month: YearMonth,
    val yoursToSpend: Long,
    val left: Long,
    val pace: Pace,
    val untilPayday: UntilPayday?,
    val pots: List<Pot>,
) {
    data class Pace(val status: PaceStatus?, val perWeek: Long)

    /** How day-to-day spending is going against the month; null for a kind this app doesn't know yet. */
    sealed interface PaceStatus {
        data object Ahead : PaceStatus
        data class Finished(val left: Long) : PaceStatus
        data class Over(val by: Long) : PaceStatus
        data class Fast(val by: Long, val mostly: String?) : PaceStatus
        data class Slow(val by: Long) : PaceStatus
        data object OnPace : PaceStatus
        data object NothingToSpend : PaceStatus
    }

    data class UntilPayday(
        val payday: LocalDate,
        val pay: Long,
        val days: Int,
        val toSpend: Long,
        val perDay: Long,
        val toSavings: Long,
        val goingOut: List<Payment>,
    )

    data class Payment(val name: String, val amount: Long)

    data class Pot(
        val id: String,
        val name: String,
        val monthly: Long,
        val balance: Long,
        val spentThisMonth: Long,
        val target: Long?,
        val due: LocalDate?,
        val short: Long,
        val neededMonthly: Long?,
    )

    companion object {
        fun from(json: JSONObject): BudgetFigures {
            val pace = json.getJSONObject("pace")
            return BudgetFigures(
                month = YearMonth.parse(json.getString("month")),
                yoursToSpend = json.getLong("yoursToSpend"),
                left = json.getLong("left"),
                pace = Pace(status(pace.getJSONObject("status")), pace.getLong("perWeek")),
                untilPayday = json.optJSONObject("untilPayday")?.let { u ->
                    UntilPayday(
                        payday = LocalDate.parse(u.getString("payday")),
                        pay = u.getLong("pay"),
                        days = u.getInt("days"),
                        toSpend = u.getLong("toSpend"),
                        perDay = u.getLong("perDay"),
                        toSavings = u.getLong("toSavings"),
                        goingOut = u.getJSONArray("goingOut").let { a ->
                            (0 until a.length()).map { a.getJSONObject(it) }.map { Payment(it.getString("name"), it.getLong("amount")) }
                        },
                    )
                },
                pots = json.getJSONArray("pots").let { a ->
                    (0 until a.length()).map { a.getJSONObject(it) }.map { p ->
                        Pot(
                            id = p.getString("categoryID"),
                            name = p.getString("name"),
                            monthly = p.getLong("monthly"),
                            balance = p.getLong("balance"),
                            spentThisMonth = p.getLong("spentThisMonth"),
                            target = p.optLongOrNull("target"),
                            due = p.optStringOrNull("due")?.let(LocalDate::parse),
                            short = p.getLong("short"),
                            neededMonthly = p.optLongOrNull("neededMonthly"),
                        )
                    }
                },
            )
        }

        private fun status(s: JSONObject): PaceStatus? = when (s.getString("kind")) {
            "ahead" -> PaceStatus.Ahead
            "finished" -> PaceStatus.Finished(s.getLong("left"))
            "over" -> PaceStatus.Over(s.getLong("by"))
            "fast" -> PaceStatus.Fast(s.getLong("by"), s.optStringOrNull("mostly"))
            "slow" -> PaceStatus.Slow(s.getLong("by"))
            "onPace" -> PaceStatus.OnPace
            "nothingToSpend" -> PaceStatus.NothingToSpend
            else -> null
        }

        private fun JSONObject.optLongOrNull(key: String): Long? = if (has(key) && !isNull(key)) getLong(key) else null
        private fun JSONObject.optStringOrNull(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null
    }
}

/** A sentence for the screen, and whether it's a warning. */
data class Line(val text: String, val warn: Boolean = false)

/** The Budget screen's words, as the Mac's Budget screen says them (Sources/Financy/BudgetView.swift). */
object BudgetWords {
    /** "$1,234", "−$56": whole dollars, as the Mac's `dollars`. */
    fun dollars(cents: Long): String {
        val whole = BigDecimal.valueOf(cents).movePointLeft(2).abs().setScale(0, RoundingMode.HALF_EVEN)
        val body = DecimalFormat("#,##0", DecimalFormatSymbols(Locale.US)).format(whole)
        return if (cents < 0 && whole.signum() != 0) "−$$body" else "$$body"
    }

    /** "Dec 31" */
    fun monthDay(d: LocalDate): String = "${d.month.getDisplayName(TextStyle.SHORT, Locale.ENGLISH)} ${d.dayOfMonth}"

    /** "Mon Dec 14" */
    fun short(d: LocalDate): String = "${d.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.ENGLISH)} ${monthDay(d)}"

    /** "today", "tomorrow", "yesterday" or "on Wed Dec 9", for the middle of a sentence. */
    fun relativeDayInline(d: LocalDate, today: LocalDate): String = when (ChronoUnit.DAYS.between(today, d)) {
        0L -> "today"
        1L -> "tomorrow"
        -1L -> "yesterday"
        else -> "on ${short(d)}"
    }

    fun monthName(m: YearMonth): String = m.month.getDisplayName(TextStyle.FULL, Locale.ENGLISH)

    fun monthTitle(b: BudgetFigures) = "Yours to spend in ${monthName(b.month)}"

    /** "left" or "over", beside the amount. */
    fun monthAside(b: BudgetFigures, today: LocalDate): String =
        if (b.left < 0) "over" else if (today.isAfter(b.month.atEndOfMonth())) "left over" else "left"

    /** How the month is going, in one sentence; null for a kind this app doesn't know. */
    fun paceSentence(b: BudgetFigures): Line? {
        val end = monthDay(b.month.atEndOfMonth())
        val week = dollars(b.pace.perWeek)
        val month = monthName(b.month)
        return when (val s = b.pace.status ?: return null) {
            is BudgetFigures.PaceStatus.Over -> Line(
                "${dollars(s.by)} more is spent and scheduled than you have this month. " +
                    "Cover it from a category with room, or from next month.",
                warn = true,
            )
            is BudgetFigures.PaceStatus.Fast ->
                Line("A bit ahead of pace${s.mostly?.let { ", mostly in $it" } ?: ""}. About $week a week gets you to $end on plan.", warn = true)
            is BudgetFigures.PaceStatus.Slow -> Line("Under pace so far. About $week a week gets you to $end on plan.")
            BudgetFigures.PaceStatus.OnPace -> Line("On pace. About $week a week gets you to $end on plan.")
            BudgetFigures.PaceStatus.Ahead -> Line("Planned from your schedule and your budget. Nothing's spent yet.")
            is BudgetFigures.PaceStatus.Finished ->
                if (s.left >= 0) Line("$month finished ${dollars(s.left)} under plan.")
                else Line("$month finished ${dollars(-s.left)} over plan.", warn = true)
            BudgetFigures.PaceStatus.NothingToSpend -> Line(
                "Bills and what's set aside take everything coming in this month, so there's nothing left for day to day.",
                warn = true,
            )
        }
    }

    fun paydayTitle(u: BudgetFigures.UntilPayday) = "Yours to spend until payday, ${short(u.payday)}"

    fun paydayAside(u: BudgetFigures.UntilPayday) = "for ${u.days} ${if (u.days == 1) "day" else "days"}"

    fun perDay(u: BudgetFigures.UntilPayday) = "About ${dollars(u.perDay)} a day. ${beforePayday(u)}"

    /** What goes out before payday that's already counted. */
    fun beforePayday(u: BudgetFigures.UntilPayday): String {
        val parts = u.goingOut.take(2).map { "${it.name} (${dollars(it.amount)})" }.toMutableList()
        if (u.toSavings > 0) parts += "the ${dollars(u.toSavings)} to savings"
        if (parts.isEmpty()) return "Nothing fixed goes out before then."
        val list = if (parts.size == 1) parts[0] else parts.dropLast(1).joinToString(", ") + " and " + parts.last()
        val one = parts.size == 1
        return "${list.replaceFirstChar { it.uppercase() }} ${if (one) "goes" else "go"} out before then and " +
            "${if (one) "is" else "are"} already counted."
    }

    fun payLands(u: BudgetFigures.UntilPayday, month: YearMonth, today: LocalDate) =
        "Your ${dollars(u.pay)} pay lands ${relativeDayInline(u.payday, today)}. ${monthName(month)}'s plan picks up from there."

    const val POTS_TITLE = "Set aside"
    const val POTS_SUBTITLE = "Put away each month for savings and for costs that come once or twice a year."
    const val POTS_EMPTY = "Categories marked irregular are set aside here, a little each month, before day to day."

    /** A pot's state: overspent, empty, a monthly amount, or how it's doing toward its next payment. */
    fun potStatus(p: BudgetFigures.Pot): Line {
        if (p.balance < 0) return Line("${dollars(-p.balance)} more spent than set aside", warn = true)
        if (p.balance == 0L && p.monthly == 0L && p.target == null) return Line("Nothing set aside yet")
        val due = p.due
        if (due == null || p.target == null) return Line("${dollars(p.monthly)} a month")
        val whenDue = "Due ${monthDay(due)}"
        if (p.short == 0L) return Line("$whenDue · on track")
        val fix = p.neededMonthly?.let { " ${dollars(it)} a month would cover it." } ?: ""
        return Line("$whenDue · ${dollars(p.short)} short.$fix", warn = true)
    }

    fun potDetail(p: BudgetFigures.Pot): Line {
        val status = potStatus(p)
        val spent = if (p.spentThisMonth > 0) " · ${dollars(p.spentThisMonth)} spent from it this month" else ""
        return status.copy(text = status.text + spent)
    }

    /** What's in the pot, "$300", and "of $600" when it's saving toward a payment. */
    fun potTarget(p: BudgetFigures.Pot): String? = p.target?.let { "of ${dollars(it)}" }

    fun potLabel(p: BudgetFigures.Pot): String =
        "${p.name}. In the pot ${dollars(p.balance)}${p.target?.let { " of ${dollars(it)}" } ?: ""}. " +
            "${potDetail(p).text.replace(" · ", ", ")}."
}

private const val UNREADABLE = "Financy's engine didn't give an answer it could read."

private sealed interface BudgetLoad {
    data object Loading : BudgetLoad
    data class Shown(val figures: BudgetFigures) : BudgetLoad
    data class Refused(val message: String) : BudgetLoad
}

/**
 * The Budget tab, read-only: this month's pace, what's left until payday, and the pots. `read` asks the engine
 * (`HouseholdModel.change`); it's asked again whenever the tab is shown or another household opens.
 */
@Composable
fun BudgetScreen(session: Long, read: (JSONObject, (Answer) -> Unit) -> Unit, modifier: Modifier = Modifier) {
    var load by remember(session) { mutableStateOf<BudgetLoad>(BudgetLoad.Loading) }
    LaunchedEffect(session) {
        read(JSONObject().put("call", "budget")) { answer ->
            load = when (answer) {
                is Answer.Ok -> try {
                    BudgetLoad.Shown(BudgetFigures.from(answer.result))
                } catch (e: JSONException) {
                    BudgetLoad.Refused(UNREADABLE)
                } catch (e: DateTimeParseException) {
                    BudgetLoad.Refused(UNREADABLE)
                }
                is Answer.Refused -> BudgetLoad.Refused(answer.message)
            }
        }
    }
    when (val l = load) {
        BudgetLoad.Loading -> Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        is BudgetLoad.Refused -> Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text(l.message, style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center)
        }
        is BudgetLoad.Shown -> BudgetContent(l.figures, LocalDate.now(), modifier)
    }
}

@Composable
fun BudgetContent(b: BudgetFigures, today: LocalDate, modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        MonthCard(b, today)
        b.untilPayday?.let { PaydayCard(it, b.month, today) }
        Pots(b.pots)
    }
}

@Composable
private fun MonthCard(b: BudgetFigures, today: LocalDate) {
    Hero(
        title = BudgetWords.monthTitle(b),
        amount = BudgetWords.dollars(kotlin.math.abs(b.left)),
        aside = BudgetWords.monthAside(b, today),
        amountWarn = b.left < 0,
        lines = listOfNotNull(BudgetWords.paceSentence(b)),
    )
}

@Composable
private fun PaydayCard(u: BudgetFigures.UntilPayday, month: YearMonth, today: LocalDate) {
    Hero(
        title = BudgetWords.paydayTitle(u),
        amount = BudgetWords.dollars(u.toSpend),
        aside = BudgetWords.paydayAside(u),
        amountWarn = false,
        lines = listOf(Line(BudgetWords.perDay(u)), Line(BudgetWords.payLands(u, month, today))),
    )
}

/** A title, a large amount with a word beside it, and sentences under it. TalkBack reads the first three as one. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Hero(title: String, amount: String, aside: String, amountWarn: Boolean, lines: List<Line>) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) { heading() }) {
                Text(title, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.Bottom) {
                    Text(
                        amount,
                        style = MaterialTheme.typography.displaySmall,
                        color = if (amountWarn) MaterialTheme.colorScheme.error else Color.Unspecified,
                    )
                    Text(aside, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 4.dp))
                }
            }
            for (line in lines) {
                Text(
                    line.text,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    color = if (line.warn) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}

@Composable
private fun Pots(pots: List<BudgetFigures.Pot>) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(BudgetWords.POTS_TITLE, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(BudgetWords.POTS_SUBTITLE, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (pots.isEmpty()) {
            Text(BudgetWords.POTS_EMPTY, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
        }
        pots.forEachIndexed { i, pot ->
            if (i > 0) HorizontalDivider()
            PotRow(pot)
        }
    }
}

/** A pot: what's in it, toward what it's next paid out for, and how that's going. Read by TalkBack as one sentence. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PotRow(p: BudgetFigures.Pot) {
    val detail = BudgetWords.potDetail(p)
    Column(
        Modifier.fillMaxWidth().padding(vertical = 12.dp).clearAndSetSemantics { contentDescription = BudgetWords.potLabel(p) },
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(p.name, style = MaterialTheme.typography.titleMedium)
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Bottom) {
                Text(BudgetWords.dollars(p.balance), style = MaterialTheme.typography.titleMedium,
                    color = if (p.balance < 0) MaterialTheme.colorScheme.error else Color.Unspecified)
                BudgetWords.potTarget(p)?.let {
                    Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        val target = p.target
        if (target != null && target > 0) {
            LinearProgressIndicator(
                progress = { (p.balance.coerceAtLeast(0).toFloat() / target).coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth(),
                color = if (detail.warn) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
            )
        }
        Text(detail.text, style = MaterialTheme.typography.bodyMedium,
            color = if (detail.warn) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
