package org.telegram.android.ui.navigation

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Mirrors `submodules/TelegramUI/Components/TabBarLayout/Tests/TabBarItemsLayoutTests.swift`.
 *
 * The expected frames there were read from a `UITabBarController` in the iOS 27 simulator at
 * scale 3, so these assertions pin the Android port to UIKit's own numbers.
 */
class TabBarLayoutTest {
    private fun system(widths: List<Float>, available: Float, hasAccessory: Boolean = false): TabBarLayout.Result {
        return TabBarLayout.system(
            fittedItemWidths = widths,
            availableLength = available,
            hasAccessory = hasAccessory,
            scale = 3f,
        )
    }

    private fun assertFrames(
        layout: TabBarLayout.Result,
        width: Float,
        xAndWidths: List<Pair<Float, Float>>,
    ) {
        assertEquals(width, layout.width, 0.001f)
        assertEquals(62f, layout.height, 0.001f)
        assertEquals(xAndWidths.size, layout.itemFrames.size)
        layout.itemFrames.forEachIndexed { index, frame ->
            assertEquals(xAndWidths[index].first, frame.x, 0.001f)
            assertEquals(xAndWidths[index].second, frame.width, 0.001f)
            assertEquals(4f, frame.y, 0.001f)
            assertEquals(54f, frame.height, 0.001f)
        }
    }

    @Test
    fun system_fourItems_402Wide_equalAndOverlapping() {
        // Contacts, Calls, Chats, Settings on a 402pt screen: the bar is 402 - 2 * 21 = 360.
        assertFrames(
            system(listOf(44.666666666666664f, 28f, 28.666666666666668f, 41.333333333333336f), 360f),
            360f,
            listOf(4f to 95f, 89.6667f to 95f, 175.3333f to 95f, 261f to 95f),
        )
    }

    @Test
    fun system_fourItems_320Wide_proportional() {
        assertFrames(
            system(listOf(44.666666666666664f, 28f, 28.666666666666668f, 41.333333333333336f), 278f),
            278f,
            listOf(4f to 84.7866f, 68.7866f to 81.7378f, 130.5244f to 81.7378f, 192.2622f to 81.7378f),
        )
    }

    @Test
    fun system_fourShortItems_widerItems() {
        assertFrames(
            system(listOf(28f, 28f, 28f, 28f), 360f),
            360f,
            listOf(4f to 98f, 88.6667f to 98f, 173.3333f to 98f, 258f to 98f),
        )
    }

    @Test
    fun system_fourItems_longTitle_proportional() {
        assertFrames(
            system(listOf(93.66666666666667f, 28f, 28.666666666666668f, 41.333333333333336f), 360f),
            360f,
            listOf(4f to 155.9054f, 131.9054f to 93.3649f, 197.2702f to 93.3649f, 262.6351f to 93.3649f),
        )
    }

    @Test
    fun system_fiveItems() {
        assertFrames(
            system(
                listOf(44.666666666666664f, 28f, 28.666666666666668f, 41.333333333333336f, 35f),
                360f,
            ),
            360f,
            listOf(4f to 78.6667f, 72.3333f to 78.6667f, 140.6667f to 78.6667f, 209f to 78.6667f, 277.3333f to 78.6667f),
        )
    }

    @Test
    fun system_twoAndThreeItems_hugTheirItems() {
        assertFrames(
            system(listOf(28f, 41.333333333333336f), 360f),
            188f,
            listOf(4f to 94f, 90f to 94f),
        )
        assertFrames(
            system(listOf(44.666666666666664f, 28.666666666666668f, 41.333333333333336f), 360f),
            274f,
            listOf(4f to 94f, 90f to 94f, 176f to 94f),
        )
    }

    @Test
    fun system_threeItemsWithAccessory_fillTheLength() {
        val layout = system(
            listOf(44.666666666666664f, 28.666666666666668f, 41.333333333333336f),
            290f,
            hasAccessory = true,
        )
        assertEquals(290f, layout.width, 0.001f)
        assertEquals(4f, layout.itemFrames.first().x, 0.001f)
        assertEquals(286f, layout.itemFrames.last().x + layout.itemFrames.last().width, 0.001f)
    }

    @Test
    fun floatingBottomInset_matchesThePlatterMinimum() {
        // 21pt from the bottom edge, higher by however far the safe area reaches past the
        // home affordance's 21pt allowance in a 34pt portrait inset.
        assertEquals(21f, TabBarLayout.floatingBottomInset(0f), 0.001f)
        assertEquals(21f, TabBarLayout.floatingBottomInset(21f), 0.001f)
        assertEquals(21f, TabBarLayout.floatingBottomInset(34f), 0.001f)
        assertEquals(25f, TabBarLayout.floatingBottomInset(38f), 0.001f)
    }
}
