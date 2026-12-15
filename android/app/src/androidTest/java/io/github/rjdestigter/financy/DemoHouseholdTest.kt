package io.github.rjdestigter.financy

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Opens the made-up household through the engine and moves between the tabs. */
@RunWith(AndroidJUnit4::class)
class DemoHouseholdTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun opensTheMadeUpHousehold() {
        compose.onNodeWithText("Try with a made-up household").performClick()
        // The engine opens it off the main thread.
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasText("Made-up household")).fetchSemanticsNodes().isNotEmpty()
        }
        compose.waitUntil(timeoutMillis = 30_000) {
            compose.onAllNodes(hasText("At a glance")).fetchSemanticsNodes().isNotEmpty()
        }
        for (tab in listOf("Overview", "Coming up", "Cash flow", "Budget")) {
            compose.onNodeWithText(tab).assertIsDisplayed()
        }
        compose.onNodeWithText("Budget").performClick()
        compose.waitUntil(timeoutMillis = 30_000) { compose.onAllNodes(hasText("Set aside")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Open your file").assertIsDisplayed()
    }
}
