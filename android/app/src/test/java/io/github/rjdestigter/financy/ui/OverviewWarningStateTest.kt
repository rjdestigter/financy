package io.github.rjdestigter.financy.ui

import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** When the low-point card warns, on made-up figures. */
class OverviewWarningStateTest {
    private val today = LocalDate.of(2026, 12, 7)

    private fun overview(balance: Long, alert: Long?, belowZero: LocalDate? = null) = Overview(
        today = today, cashOnHand = 0, cardsOwed = 0, nextPay = null, lookAheadDays = 14, main = null,
        low = Overview.LowPoint(today, balance, alert, belowAlert = alert != null && balance < alert),
        belowZero = belowZero, accounts = emptyList(),
    )

    @Test
    fun overdrawnTodayWithNoAlertWarns() {
        val o = overview(-5_000, alert = null, belowZero = today)
        assertTrue(o.isWarning)
        // Already below today: the figure says so, so there's no "Goes below $0 on …" line.
        assertNull(o.goesBelowZero)
    }

    @Test
    fun underTheAlertWarns() = assertTrue(overview(20_000, alert = 30_000).isWarning)

    @Test
    fun belowZeroLaterWarns() {
        val o = overview(10_000, alert = null, belowZero = today.plusDays(3))
        assertTrue(o.isWarning)
        assertEquals(today.plusDays(3), o.goesBelowZero)
    }

    @Test
    fun aboveTheAlertAndAboveZeroDoesNot() = assertFalse(overview(50_000, alert = 30_000).isWarning)
}
