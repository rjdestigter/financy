package io.github.rjdestigter.financy.ui

import io.github.rjdestigter.financy.ui.BudgetFigures.PaceStatus
import java.time.LocalDate
import java.time.YearMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Budget screen's sentences, as the Mac's Budget screen says them. */
class BudgetWordsTest {
    private val today = LocalDate.of(2026, 12, 7)

    private fun month(status: PaceStatus?, left: Long = 45_000, perWeek: Long = 12_600) = BudgetFigures(
        month = YearMonth.of(2026, 12), yoursToSpend = 150_000, left = left,
        pace = BudgetFigures.Pace(status, perWeek), untilPayday = null, pots = emptyList(),
    )

    private fun payday(goingOut: List<BudgetFigures.Payment>, toSavings: Long = 0) = BudgetFigures.UntilPayday(
        payday = LocalDate.of(2026, 12, 8), pay = 210_000, days = 1, toSpend = 4_000, perDay = 4_000,
        toSavings = toSavings, goingOut = goingOut,
    )

    private fun pot(balance: Long = 30_000, monthly: Long = 5_000, target: Long? = 60_000, short: Long = 0) = BudgetFigures.Pot(
        id = "p", name = "Car insurance", monthly = monthly, balance = balance, spentThisMonth = 0, target = target,
        due = target?.let { LocalDate.of(2027, 3, 31) }, short = short, neededMonthly = if (short > 0) 7_500 else null,
    )

    @Test
    fun dollarsAreWholeWithTheMacsMinus() {
        assertEquals("$1,235", BudgetWords.dollars(123_460))
        // Half a dollar rounds to even, as the Mac's NumberFormatter does.
        assertEquals("$1,234", BudgetWords.dollars(123_450))
        assertEquals("$0", BudgetWords.dollars(0))
        assertEquals("$0", BudgetWords.dollars(-40))
        assertEquals("−$56", BudgetWords.dollars(-5_600))
        assertEquals("$1,000,000", BudgetWords.dollars(100_000_000))
    }

    @Test
    fun daysReadAsTheMacSaysThem() {
        assertEquals("today", BudgetWords.relativeDayInline(today, today))
        assertEquals("tomorrow", BudgetWords.relativeDayInline(today.plusDays(1), today))
        assertEquals("on Fri Jan 1", BudgetWords.relativeDayInline(LocalDate.of(2027, 1, 1), today))
    }

    @Test
    fun paceSaysHowTheMonthIsGoing() {
        assertEquals(Line("On pace. About $126 a week gets you to Dec 31 on plan."), BudgetWords.paceSentence(month(PaceStatus.OnPace)))
        assertEquals(
            Line("A bit ahead of pace, mostly in Groceries. About $126 a week gets you to Dec 31 on plan.", warn = true),
            BudgetWords.paceSentence(month(PaceStatus.Fast(2_000, "Groceries"))),
        )
        assertTrue(BudgetWords.paceSentence(month(PaceStatus.Over(3_000)))!!.text.startsWith("$30 more is spent and scheduled"))
        assertEquals(Line("December finished $12 over plan.", warn = true), BudgetWords.paceSentence(month(PaceStatus.Finished(-1_200))))
        assertEquals(null, BudgetWords.paceSentence(month(null)))
    }

    @Test
    fun overIsSaidBesideTheAmount() {
        assertEquals("left", BudgetWords.monthAside(month(PaceStatus.OnPace), today))
        assertEquals("over", BudgetWords.monthAside(month(PaceStatus.Over(500), left = -500), today))
        assertEquals("left over", BudgetWords.monthAside(month(PaceStatus.Finished(0), left = 0), LocalDate.of(2027, 1, 2)))
    }

    @Test
    fun beforePaydayListsWhatsAlreadyCounted() {
        assertEquals("Nothing fixed goes out before then.", BudgetWords.beforePayday(payday(emptyList())))
        assertEquals(
            "Phone (\$55) goes out before then and is already counted.",
            BudgetWords.beforePayday(payday(listOf(BudgetFigures.Payment("Phone", 5_500)))),
        )
        assertEquals(
            "Rent (\$1,800), Phone (\$55) and the \$200 to savings go out before then and are already counted.",
            BudgetWords.beforePayday(
                payday(listOf(BudgetFigures.Payment("Rent", 180_000), BudgetFigures.Payment("Phone", 5_500),
                    BudgetFigures.Payment("Gym", 4_000)), toSavings = 20_000),
            ),
        )
        assertEquals(
            "The \$800 to savings goes out before then and is already counted.",
            BudgetWords.beforePayday(payday(emptyList(), toSavings = 80_000)),
        )
        assertEquals("for 1 day", BudgetWords.paydayAside(payday(emptyList())))
        assertEquals(
            "Your \$2,100 pay lands tomorrow. December's plan picks up from there.",
            BudgetWords.payLands(payday(emptyList()), YearMonth.of(2026, 12), today),
        )
    }

    @Test
    fun aPotSaysHowItsDoing() {
        assertEquals(Line("Due Mar 31 · on track"), BudgetWords.potStatus(pot()))
        assertEquals(Line("Due Mar 31 · $150 short. $75 a month would cover it.", warn = true), BudgetWords.potStatus(pot(short = 15_000)))
        assertEquals(Line("$50 a month"), BudgetWords.potStatus(pot(target = null)))
        assertEquals(Line("Nothing set aside yet"), BudgetWords.potStatus(pot(balance = 0, monthly = 0, target = null)))
        val over = BudgetWords.potStatus(pot(balance = -2_000))
        assertTrue(over.warn)
        assertEquals("$20 more spent than set aside", over.text)
        assertFalse(BudgetWords.potLabel(pot()).isBlank())
        assertEquals("Car insurance. In the pot $300 of $600. Due Mar 31, on track.", BudgetWords.potLabel(pot()))
    }
}
