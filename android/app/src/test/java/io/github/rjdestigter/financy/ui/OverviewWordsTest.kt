package io.github.rjdestigter.financy.ui

import io.github.rjdestigter.financy.ui.OverviewWords.mediumDay
import io.github.rjdestigter.financy.ui.OverviewWords.money
import io.github.rjdestigter.financy.ui.OverviewWords.shortDay
import io.github.rjdestigter.financy.ui.OverviewWords.spokenMoney
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Test

/** Money and days in the Mac's words. */
class OverviewWordsTest {
    @Test
    fun wholeDollarsRoundedAsTheMacRounds() {
        assertEquals("$0", money(0))
        assertEquals("$12", money(1_250))
        assertEquals("$14", money(1_350))
        assertEquals("$1,234,568", money(123_456_789))
        assertEquals("−$310", money(-31_000))
        assertEquals("+$2,400", money(240_000, sign = true))
        assertEquals("$0", money(0, sign = true))
        assertEquals("minus $310", spokenMoney(-31_000))
    }

    @Test
    fun days() {
        assertEquals("Tue Dec 15", shortDay(LocalDate.of(2026, 12, 15)))
        assertEquals("Feb 29, 2028", mediumDay(LocalDate.of(2028, 2, 29)))
    }
}
