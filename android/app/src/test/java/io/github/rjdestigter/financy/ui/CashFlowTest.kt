package io.github.rjdestigter.financy.ui

import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Test

class CashFlowTest {
    private val today = LocalDate.of(2026, 12, 7)

    private fun row(day: Int, amount: Long, balance: Long?, recorded: Boolean, skipped: Boolean = false) = CashFlow.Row(
        id = "$day$amount", date = LocalDate.of(2026, 12, day), name = "Row", detail = "", amount = amount,
        balance = balance, isRecorded = recorded, isTransfer = false, skipped = skipped,
    )

    @Test
    fun pointsTakeEachDaysLastBalanceAndTodays() {
        val ledger = CashFlow.Ledger(today, LocalDate.of(2026, 12, 31), listOf(
            row(1, -1_000, 50_000, true),
            row(1, -2_000, 48_000, true),
            row(10, -60_000, -12_000, false),
            // Skipped: listed, but it moves nothing.
            row(12, -5_000, -17_000, false, skipped = true),
            row(15, 100_000, 88_000, false),
        ))
        val points = CashFlow.points(ledger, 48_000)
        assertEquals(listOf(
            CashFlow.Point(LocalDate.of(2026, 12, 1), 48_000),
            CashFlow.Point(today, 48_000),
            CashFlow.Point(LocalDate.of(2026, 12, 10), -12_000),
            CashFlow.Point(LocalDate.of(2026, 12, 15), 88_000),
        ), points)
        assertEquals(CashFlow.Point(LocalDate.of(2026, 12, 10), -12_000), CashFlow.lowest(points, today))
        assertEquals(CashFlow.Point(LocalDate.of(2026, 12, 31), 88_000), CashFlow.closing(points, ledger.through))
    }

    @Test
    fun anEmptyLedgerIsTodayAlone() {
        val ledger = CashFlow.Ledger(today, today.plusDays(60), emptyList())
        val points = CashFlow.points(ledger, 0)
        assertEquals(listOf(CashFlow.Point(today, 0)), points)
        assertEquals(CashFlow.Point(today, 0), CashFlow.lowest(points, today))
        assertEquals(CashFlow.Point(today.plusDays(60), 0), CashFlow.closing(points, ledger.through))
    }

    @Test
    fun cashIsByKindAsOnTheMac() {
        val kinds = listOf("chequing", "savings", "cash", "creditCard", "loan", "investment", "asset")
        assertEquals(listOf("chequing", "savings", "cash"), kinds.filter { CashFlow.Account("a", "A", it, 0).isCash })
    }

    @Test
    fun moneyIsWrittenAsOnTheMac() {
        assertEquals("$1,234.56", CashFlow.money(123_456))
        assertEquals("−$45.20", CashFlow.money(-4_520))
        assertEquals("+$45.20", CashFlow.money(4_520, sign = true))
        assertEquals("$0.00", CashFlow.money(0, sign = true))
        assertEquals("−$1,235", CashFlow.money(-123_456, decimals = false))
        assertEquals("Mon Dec 7", CashFlow.short(today))
        assertEquals("Dec 7, 2026", CashFlow.medium(today))
    }
}
