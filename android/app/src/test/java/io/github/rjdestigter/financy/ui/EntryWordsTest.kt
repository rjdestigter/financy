package io.github.rjdestigter.financy.ui

import io.github.rjdestigter.financy.ui.EntryWords.Line
import io.github.rjdestigter.financy.ui.EntryWords.Sum
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EntryWordsTest {
    @Test
    fun amountsAsTyped() {
        assertEquals(1234L, EntryWords.cents("12.34"))
        assertEquals(1200L, EntryWords.cents("12"))
        assertEquals(1250L, EntryWords.cents("12.5"))
        assertEquals(1200L, EntryWords.cents("12."))
        assertEquals(50L, EntryWords.cents(".5"))
        assertEquals(123456L, EntryWords.cents("1,234.56"))
        assertEquals(4250L, EntryWords.cents(" $42.50 "))
        assertEquals(0L, EntryWords.cents("0"))
    }

    @Test
    fun notAmounts() {
        for (typed in listOf("", " ", "12.345", "-5", "abc", "1.2.3", "$", ".", "12,34.5x", "42,50", "1,23", "1234,567", ",5"))
            assertNull(typed, EntryWords.cents(typed))
        assertEquals(1_234_567_890L, EntryWords.cents("12,345,678.90"))
        assertEquals(123_400L, EntryWords.cents("1,234"))
    }

    @Test
    fun printedTimes() {
        assertEquals("09:05", EntryWords.time("9:05"))
        assertEquals("14:05", EntryWords.time(" 14:05 "))
        assertEquals("00:00", EntryWords.time("0.00"))
        assertEquals("23:59", EntryWords.time("23:59"))
        assertEquals("14:05", EntryWords.time("1405"))
        assertEquals("09:05", EntryWords.time("905"))
        for (typed in listOf("", "24:00", "12:60", "2460", "2pm", "12:5", "5", "12345")) assertNull(typed, EntryWords.time(typed))
    }

    @Test
    fun linesAndTaxesAddUpToTheCent() {
        val lines = listOf(Line("10.99", false), Line("4.01", false), Line("1.00", true))
        val sum = EntryWords.sum(lines, listOf("0.70", ""), "14.70")
        assertEquals(Sum.Of(1470, 1470), sum)
        assertTrue((sum as Sum.Of).addsUp)
    }

    @Test
    fun aCentOffDoesntAddUp() {
        val sum = EntryWords.sum(listOf(Line("10.00", false)), listOf("0.50"), "10.49") as Sum.Of
        assertFalse(sum.addsUp)
        assertEquals(1050L, sum.lines)
        assertEquals(1049L, sum.total)
    }

    @Test
    fun incompleteUntilEveryAmountIsTyped() {
        assertEquals(Sum.Incomplete, EntryWords.sum(listOf(Line("", false)), emptyList(), "10"))
        assertEquals(Sum.Incomplete, EntryWords.sum(listOf(Line("10", false)), listOf("x"), "10"))
        assertEquals(Sum.Incomplete, EntryWords.sum(listOf(Line("10", false)), emptyList(), ""))
        assertEquals(Sum.Incomplete, EntryWords.sum(emptyList(), emptyList(), "10"))
    }

    @Test
    fun moneyAndDays() {
        assertEquals("−$42.50", EntryWords.money(-4250))
        assertEquals("+$1,234.56", EntryWords.money(123456, sign = true))
        assertEquals("$0.00", EntryWords.money(0, sign = true))
        assertEquals("Tue Dec 15, 2026", EntryWords.day(LocalDate.of(2026, 12, 15)))
        assertEquals("Tue Feb 29, 2028", EntryWords.day(LocalDate.of(2028, 2, 29)))
        assertEquals("12.30", EntryWords.dollars(1230).toPlainString())
        assertEquals("-0.05", EntryWords.dollars(-5).toPlainString())
    }
}
