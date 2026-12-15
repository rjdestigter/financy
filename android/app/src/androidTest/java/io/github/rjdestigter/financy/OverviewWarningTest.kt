package io.github.rjdestigter.financy

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.rjdestigter.financy.ui.FinancyTheme
import io.github.rjdestigter.financy.ui.Overview
import io.github.rjdestigter.financy.ui.OverviewContent
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The plain warnings, on made-up figures: under the alert, and below $0 later on. */
@RunWith(AndroidJUnit4::class)
class OverviewWarningTest {
    @get:Rule
    val compose = createComposeRule()

    private val today = LocalDate.of(2026, 12, 7)
    private val chequing = Overview.AccountLine("a1", "Chequing", 182_000)

    private fun overview(low: Overview.LowPoint, belowZero: LocalDate? = null) = Overview(
        today = today, cashOnHand = 182_000, cardsOwed = 64_000, nextPay = null, lookAheadDays = 14,
        main = chequing, low = low, belowZero = belowZero, accounts = listOf(chequing),
    )

    @Test
    fun underTheAlert() {
        var opened: String? = null
        val low = Overview.LowPoint(today.plusDays(5), 26_000, alert = 30_000, belowAlert = true)
        compose.setContent { FinancyTheme { OverviewContent(overview(low)) { opened = it } } }
        compose.onNodeWithText("$260 on Sat Dec 12").assertIsDisplayed()
        compose.onNodeWithContentDescription("Warning. That's $40 under your $300 alert.").assertIsDisplayed()
        compose.onNodeWithText("Next pay: none scheduled").assertIsDisplayed()
        compose.onNodeWithText("Open Cash flow").performClick()
        assertEquals("a1", opened)
    }

    @Test
    fun belowZeroLaterOn() {
        val low = Overview.LowPoint(today.plusDays(9), -12_000, alert = 30_000, belowAlert = true)
        compose.setContent { FinancyTheme { OverviewContent(overview(low, belowZero = today.plusDays(8))) {} } }
        compose.onNodeWithContentDescription("minus $120 on Wed Dec 16").assertIsDisplayed()
        compose.onNodeWithContentDescription("Warning. Goes below $0 on Dec 15, 2026 if everything goes as planned.")
            .assertIsDisplayed()
    }

    @Test
    fun aboveTheAlertHasNoWarning() {
        val low = Overview.LowPoint(today, 81_000, alert = 30_000, belowAlert = false)
        compose.setContent { FinancyTheme { OverviewContent(overview(low)) {} } }
        compose.onNodeWithText("$810 today").assertIsDisplayed()
        compose.onNodeWithText("$510 above your $300 alert.").assertIsDisplayed()
        assertEquals(0, compose.onAllNodes(androidx.compose.ui.test.hasContentDescription("Warning", substring = true))
            .fetchSemanticsNodes().size)
    }
}
