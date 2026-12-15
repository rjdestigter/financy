package io.github.rjdestigter.financy

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.rjdestigter.financy.engine.Answer
import io.github.rjdestigter.financy.engine.NativeEngine
import io.github.rjdestigter.financy.ui.BudgetFigures
import io.github.rjdestigter.financy.ui.BudgetWords
import java.time.LocalDate
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The Budget tab of the made-up household shows the engine's figures, and TalkBack can read them. */
@RunWith(AndroidJUnit4::class)
class BudgetScreenTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    /** The engine's own answer for the made-up household today, to check the screen against. */
    private fun expected(): BudgetFigures {
        val today = LocalDate.now()
        val session = (NativeEngine.demo(today) as Answer.Ok).result.getLong("session")
        try {
            val answer = NativeEngine.call(session, JSONObject().put("call", "budget").put("today", today.toString()))
            return BudgetFigures.from((answer as Answer.Ok).result)
        } finally {
            NativeEngine.close(session)
        }
    }

    @Test
    fun showsThePacePaydayAndPots() {
        val b = expected()
        val today = LocalDate.now()
        compose.onNodeWithText("Try with a made-up household").performClick()
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasText("Made-up household")).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText("Budget").performClick()
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasText(BudgetWords.monthTitle(b))).fetchSemanticsNodes().isNotEmpty()
        }

        // This month: what's left, and the pace sentence. The hero is one heading for TalkBack.
        val hero = SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading) and hasText(BudgetWords.monthTitle(b)) and
            hasText(BudgetWords.dollars(kotlin.math.abs(b.left))) and hasText(BudgetWords.monthAside(b, today))
        compose.onNode(hero, useUnmergedTree = false).assertIsDisplayed()
        BudgetWords.paceSentence(b)?.let { compose.onNodeWithText(it.text).performScrollTo().assertIsDisplayed() }

        // Until payday, when a pay comes before the month ends.
        b.untilPayday?.let { u ->
            compose.onNodeWithText(BudgetWords.paydayTitle(u)).performScrollTo().assertIsDisplayed()
            compose.onNodeWithText(BudgetWords.perDay(u)).performScrollTo().assertIsDisplayed()
            compose.onNodeWithText(BudgetWords.payLands(u, b.month, today)).performScrollTo().assertIsDisplayed()
        }

        // The pots, each read by TalkBack as one sentence.
        compose.onNodeWithText(BudgetWords.POTS_TITLE).performScrollTo().assertIsDisplayed()
        assertTrue("the made-up household sets money aside", b.pots.isNotEmpty())
        for (pot in b.pots) {
            compose.onNode(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf(BudgetWords.potLabel(pot))))
                .performScrollTo().assertIsDisplayed()
        }
    }
}
