package io.github.rjdestigter.financy

import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The add button on the made-up household: a transaction recorded and undone, and a receipt that must add up. */
@RunWith(AndroidJUnit4::class)
class EntryTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun waitFor(matcher: SemanticsMatcher) =
        compose.waitUntil(timeoutMillis = 30_000) { compose.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty() }

    private fun open(item: String) {
        compose.onNodeWithText("Try with a made-up household").performClick()
        waitFor(hasText("At a glance"))
        compose.onNodeWithContentDescription("Add a transaction or a receipt").performClick()
        compose.onNodeWithText(item).performClick()
        waitFor(hasText("Description") or hasText("Store"))
    }

    @Test
    fun recordsATransactionAndUndoesIt() {
        open("Record a transaction")
        compose.onNodeWithTag("entryAction").assertIsNotEnabled()
        compose.onNodeWithTag("entryAmount").performTextInput("42.5")
        compose.onNodeWithTag("entryPayee").performTextInput("Corner Store")
        compose.onNodeWithTag("entryAction").assertIsEnabled().performClick()

        waitFor(hasText("Recorded Corner Store: −$42.50 from Everyday Chequing."))
        // Shown in Cash flow, read afresh.
        compose.onNodeWithText("Cash flow").performClick()
        waitFor(hasText("Recorded"))
        val row = hasContentDescription("Corner Store, Added in Financy, $42.50 out", substring = true)
        compose.onNodeWithTag("cashFlow").performScrollToNode(row)
        compose.onNode(row).assertExists()

        // Undo takes it back, and Cash flow reads the household again.
        compose.onNodeWithText("Undo").performClick()
        waitFor(hasText("Recorded"))
        compose.waitUntil(timeoutMillis = 30_000) {
            runCatching { compose.onNodeWithTag("cashFlow").performScrollToNode(row) }.isFailure
        }
    }

    @Test
    fun aTransferNeedsAnotherAccount() {
        open("Record a transaction")
        compose.onNodeWithTag("kind:transfer").performClick()
        compose.onNodeWithTag("entryAmount").performTextInput("300")
        compose.onNodeWithTag("entryAction").assertIsNotEnabled()
        compose.onNodeWithTag("entryTo").performClick()
        compose.onNodeWithText("High-Interest Savings").performClick()
        compose.onNodeWithTag("entryAction").assertIsEnabled().performClick()
        waitFor(hasText("Recorded $300.00 from Everyday Chequing to High-Interest Savings."))
    }

    @Test
    fun aReceiptMustAddUpToItsTotal() {
        open("Add a receipt")
        compose.onNodeWithTag("receiptStore").performTextInput("Maple Grocer")
        compose.onNodeWithTag("receiptTime").performTextInput("25:00")
        compose.onNodeWithText("Type a time like 14:05.").assertExists()
        compose.onNodeWithTag("receiptTime").performTextReplacement("9:05")
        compose.onNodeWithTag("receiptLine:0").performTextInput("BREAD WW")
        compose.onNodeWithTag("receiptAmount:0").performTextInput("4.99")
        compose.onNodeWithTag("receiptAddLine").performScrollTo().performClick()
        compose.onNodeWithTag("receiptLine:1").performScrollTo().performTextInput("COUPON")
        compose.onNodeWithTag("receiptAmount:1").performScrollTo().performTextInput("1.00")
        compose.onNodeWithTag("receiptDiscount:1").performScrollTo().performClick()
        compose.onNodeWithTag("receiptTax:0").performScrollTo().performTextInput("0.20")
        compose.onNodeWithTag("receiptTotal").performScrollTo().performTextInput("4.20")

        // 4.99 − 1.00 + 0.20 is 4.19: a cent short, so Add waits.
        compose.onNodeWithTag("receiptSum").performScrollTo()
        compose.onNodeWithText("The lines and taxes add up to $4.19, not the total of $4.20.").assertExists()
        compose.onNodeWithTag("entryAction").assertIsNotEnabled()

        compose.onNodeWithTag("receiptTotal").performScrollTo().performTextReplacement("4.19")
        compose.onNodeWithText("The lines and taxes add up to the total.").assertExists()
        compose.onNodeWithTag("entryAction").assertIsEnabled().performClick()

        // Nothing in the made-up household is that purchase, so it waits for its statement.
        waitFor(hasText("Added the Maple Grocer receipt. It will attach to the purchase when that statement is imported on the Mac."))
        compose.onNodeWithText("Undo").assertExists()
    }
}
