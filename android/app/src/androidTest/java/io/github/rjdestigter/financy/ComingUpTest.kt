package io.github.rjdestigter.financy

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The Coming up tab on the made-up household: mark one as paid and undo it, skip one and put it back. */
@RunWith(AndroidJUnit4::class)
class ComingUpTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Before
    fun openComingUp() {
        compose.onNodeWithText("Try with a made-up household").performClick()
        waitFor(hasText("Made-up household"))
        compose.onNodeWithText("Coming up").performClick()
        waitFor(hasText("The next two weeks, across all accounts"))
    }

    @Test
    fun marksOneAsPaidAndUndoesIt() {
        val tag = firstTag("mark:")
        val id = tag.removePrefix("mark:")
        val name = description(tag).removePrefix("Mark ").substringBeforeLast(" as ")
        compose.onNodeWithTag(tag).performClick()
        waitFor(hasText("Marked $name as ", substring = true))
        // Recorded, so it's no longer expected.
        waitGone(tag)
        compose.onNodeWithText("Undo").performClick()
        scrollTo("mark:$id")
    }

    @Test
    fun skipsOneAndPutsItBack() {
        val tag = firstTag("skip:")
        val id = tag.removePrefix("skip:")
        val name = description(tag).removePrefix("Skip this one: ")
        compose.onNodeWithTag(tag).performClick()
        waitFor(hasText("Skipped $name on ", substring = true))
        scrollTo("unskip:$id")
        compose.onNodeWithTag("unskip:$id").assertContentDescriptionEquals("Don't skip $name")
        waitGone("skip:$id")
        compose.onNodeWithTag("unskip:$id").performClick()
        waitFor(hasText("$name is back on ", substring = true))
        scrollTo("skip:$id")
    }

    @Test
    fun buttonsNameTheirItemForTalkBack() {
        val tag = firstTag("mark:")
        assertTrue(description(tag).matches(Regex("Mark .+ as (paid|received|done)")))
    }

    private fun tagged(prefix: String) = SemanticsMatcher("test tag starts with $prefix") {
        it.config.getOrElseNullable(SemanticsProperties.TestTag) { null }?.startsWith(prefix) == true
    }

    /** The first row with that button, scrolled to: at the end of a month up to eight rows without one can come first. */
    private fun firstTag(prefix: String): String {
        scrollTo(tagged(prefix))
        return compose.onAllNodes(tagged(prefix)).fetchSemanticsNodes().first().config[SemanticsProperties.TestTag]
    }

    private fun description(tag: String): String =
        compose.onNodeWithTag(tag).fetchSemanticsNode().config[SemanticsProperties.ContentDescription].first()

    private fun waitFor(matcher: SemanticsMatcher) =
        compose.waitUntil(timeoutMillis = 30_000) { compose.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty() }

    private fun waitGone(tag: String) =
        compose.waitUntil(timeoutMillis = 30_000) { compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().isEmpty() }

    private fun scrollTo(tag: String) = scrollTo(hasTestTag(tag))

    /** The list composes only the rows on screen: scrolls until the one that matches is there. */
    private fun scrollTo(matcher: SemanticsMatcher) = compose.waitUntil(timeoutMillis = 30_000) {
        runCatching { compose.onNodeWithTag("comingUp").performScrollToNode(matcher) }.isSuccess
    }
}
