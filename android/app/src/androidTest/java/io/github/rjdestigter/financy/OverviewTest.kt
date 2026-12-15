package io.github.rjdestigter.financy

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.rjdestigter.financy.engine.Answer
import io.github.rjdestigter.financy.engine.NativeEngine
import io.github.rjdestigter.financy.ui.Overview
import io.github.rjdestigter.financy.ui.OverviewWords.money
import io.github.rjdestigter.financy.ui.OverviewWords.spokenMoney
import java.time.LocalDate
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The Overview tab on the made-up household shows the engine's own figures, and an account opens Cash flow. */
@RunWith(AndroidJUnit4::class)
class OverviewTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    /** The figures the screen should show, read straight from the engine on a demo session of its own. */
    private fun expected(): Overview {
        val today = LocalDate.now()
        val session = (NativeEngine.demo(today) as Answer.Ok).result.getLong("session")
        try {
            return (Overview.read(NativeEngine, session, today) as Overview.Result.Shown).overview
        } finally {
            NativeEngine.close(session)
        }
    }

    private fun openDemo() {
        compose.onNodeWithText("Try with a made-up household").performClick()
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasText("At a glance")).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test
    fun showsTheEnginesFigures() {
        openDemo()
        val o = expected()
        val main = o.main!!
        compose.onNodeWithText("${main.name}, lowest balance in the next ${o.lookAheadDays} days").assertIsDisplayed()
        compose.onNodeWithContentDescription("Cash on hand, ${spokenMoney(o.cashOnHand)}").performScrollTo().assertIsDisplayed()
        compose.onNodeWithContentDescription("Credit cards owed, ${spokenMoney(o.cardsOwed)}, Paid from ${main.name}")
            .performScrollTo().assertIsDisplayed()
        val pay = o.nextPay!!
        compose.onNodeWithText(money(pay.amount, sign = true)).performScrollTo().assertIsDisplayed()
        for (account in o.accounts) {
            compose.onNodeWithContentDescription("${account.name}, ${spokenMoney(account.balance)}")
                .performScrollTo().assertIsDisplayed()
        }
    }

    @Test
    fun anAccountOpensCashFlow() {
        openDemo()
        // Not the mortgage: Cash flow doesn't offer it, as on the Mac.
        val account = expected().accounts.last { it.name != "Mortgage" }
        compose.onNode(hasContentDescription("${account.name}, ", substring = true)).performScrollTo().performClick()
        compose.onNodeWithText("Cash flow").assertIsSelected()
        // Open on that account.
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasTestTag("accountPicker") and hasText(account.name)).fetchSemanticsNodes().isNotEmpty()
        }
    }
}
