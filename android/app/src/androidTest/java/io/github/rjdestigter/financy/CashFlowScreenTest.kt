package io.github.rjdestigter.financy

import androidx.compose.ui.test.assert
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Cash flow on the made-up household: an account's rows and its chart, then another account's. */
@RunWith(AndroidJUnit4::class)
class CashFlowScreenTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun waitFor(matcher: SemanticsMatcher) =
        compose.waitUntil(timeoutMillis = 30_000) { compose.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty() }

    @Test
    fun showsAnAccountsRowsAndAnother() {
        compose.onNodeWithText("Try with a made-up household").performClick()
        waitFor(hasText("Made-up household"))
        compose.onNodeWithText("Cash flow").performClick()

        // The first chequing account, its chart read out in words, and its recorded rows.
        waitFor(hasText("Recorded"))
        compose.onNodeWithTag("accountPicker").assert(hasText("Everyday Chequing"))
        compose.onNodeWithTag("balanceChart").assert(hasContentDescription("Balance chart.", substring = true))
        compose.onNodeWithTag("balanceChart").assert(hasContentDescription("today, lowest", substring = true))
        // The list builds only the rows on screen, and how far down this one is depends on today's date.
        compose.onNodeWithTag("cashFlow").performScrollToNode(hasContentDescription("00 out", substring = true))

        // Another account, picked from the list, back at the top.
        compose.onNodeWithTag("cashFlow").performScrollToNode(hasTestTag("accountPicker"))
        compose.onNodeWithTag("accountPicker").performClick()
        compose.onNodeWithText("High-Interest Savings").performClick()
        waitFor(hasTestTag("accountPicker") and hasText("High-Interest Savings"))
        waitFor(hasText("Recorded"))
        compose.onNodeWithText("Mortgage").assertDoesNotExist()
        compose.onNodeWithTag("balanceChart").assertIsDisplayed()
    }
}
