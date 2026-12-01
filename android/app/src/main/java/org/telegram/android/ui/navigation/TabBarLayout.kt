package org.telegram.android.ui.navigation

import kotlin.math.max
import kotlin.math.min

/**
 * Port of `submodules/TelegramUI/Components/TabBarLayout/Sources/TabBarItemsLayout.swift`.
 *
 * The current iOS root tab bar is not the full-width legacy bar: it is iOS 27's floating
 * capsule (`_UITabBarVisualProvider_Floating`), 62 pt thick, whose items overlap and whose
 * length hugs its three items. These functions reproduce UIKit's frames exactly; they were
 * checked against the values recorded in `TabBarItemsLayoutTests.swift`.
 */
object TabBarLayout {
    /** An item's length along the bar in every mode but horizontal regular. */
    const val ITEM_LENGTH = 56f

    /** The gap between the bar's edge and its items, on every side. */
    const val INNER_INSET = 4f

    /** A compact (icon-only) item's thickness; also the compact bar's height minus the insets. */
    const val COMPACT_ITEM_THICKNESS = 40f

    /** `tabBarCompactBarThickness`. */
    const val COMPACT_BAR_THICKNESS = COMPACT_ITEM_THICKNESS + INNER_INSET * 2f

    /** The bar's thickness in the system layout (`platterMinorDimension`). */
    const val SYSTEM_BAR_THICKNESS = 62f

    /** A system item's thickness and its minimum length along the bar. */
    const val SYSTEM_ITEM_THICKNESS = 54f

    /** A horizontal compact bar that would hug its items within this much takes the whole length. */
    private const val COMPACT_FILL_THRESHOLD = 60f

    /** A system item's title starts 35pt below its top: 7pt above the bottom of a 54pt item. */
    const val SYSTEM_TITLE_BOTTOM_INSET = 7f

    /** A regular item's title bottom inset. */
    const val TITLE_BOTTOM_INSET = 8f

    /**
     * A system item's image is centred 20pt below the item's top (`_UITabButton` centres its
     * image's alignment rect).
     */
    const val SYSTEM_ICON_CENTER_Y = 20f

    /** The floating bar sits at least 21pt from the bottom edge and from the sides. */
    const val MINIMUM_PLATTER_INSET = 21f

    /** The bar floats higher by as much as the safe area reaches past the home affordance. */
    fun floatingBottomInset(bottomSafeInset: Float): Float = max(21f, bottomSafeInset - 13f)

    /** `tabBarFloatingBottomInset`: the bar never comes closer than 8pt to the safe area. */
    fun alignedRowBottomInset(bottomInset: Float): Float = max(bottomInset, 8f)

    class ItemFrame(val x: Float, val y: Float, val width: Float, val height: Float)

    class Result(val width: Float, val height: Float, val itemFrames: List<ItemFrame>)

    private fun floorToScale(value: Float, scale: Float): Float = kotlin.math.floor(value * scale) / scale

    /** `tabBarItemsLayout`: the wide/compact bar, where items simply divide the available length. */
    fun items(
        isCompact: Boolean,
        unboundItemWidths: List<Float>,
        availableLength: Float,
        scale: Float,
    ): Result {
        val count = unboundItemWidths.size
        val thickness = if (isCompact) COMPACT_ITEM_THICKNESS else ITEM_LENGTH
        if (count == 0) {
            return Result(INNER_INSET * 2f, thickness + INNER_INSET * 2f, emptyList())
        }
        val availableItemsLength = availableLength - INNER_INSET * 2f
        val lengths: List<Float> = when {
            !isCompact -> {
                val equalLength = floorToScale(availableItemsLength / count, scale)
                if (unboundItemWidths.all { it <= equalLength }) {
                    List(count) { equalLength }
                } else {
                    val weight = availableItemsLength / unboundItemWidths.sum()
                    unboundItemWidths.map { floorToScale(it * weight, scale) }
                }
            }
            availableLength - (count * ITEM_LENGTH + INNER_INSET * 2f) < COMPACT_FILL_THRESHOLD -> {
                val equalLength = floorToScale(availableItemsLength / count, scale)
                List(count) { equalLength }
            }
            else -> List(count) { ITEM_LENGTH }
        }
        var position = INNER_INSET
        val frames = lengths.map { length ->
            val frame = ItemFrame(position, INNER_INSET, length, thickness)
            position += length
            frame
        }
        return Result(position + INNER_INSET, thickness + INNER_INSET * 2f, frames)
    }

    /**
     * `tabBarSystemItemsLayout`: iOS 27's portrait tab bar for `fittedItemWidths` (each item's
     * title width at the unselected font).
     *
     * Up to three items (without an accessory) sit 32pt apart and the bar hugs them; more fill
     * `availableLength`. The frames overlap: every item reaches past its content into its
     * neighbours' gaps, and the first and last end `INNER_INSET` inside the bar.
     */
    fun system(
        fittedItemWidths: List<Float>,
        availableLength: Float,
        hasAccessory: Boolean,
        scale: Float = 3f,
    ): Result {
        val count = fittedItemWidths.size
        if (count == 0) {
            return Result(INNER_INSET * 2f, SYSTEM_BAR_THICKNESS, emptyList())
        }
        val roundToScale: (Float) -> Float = { value -> kotlin.math.floor(value * scale + 0.5f) / scale }

        val isFlexible = count > 3 || hasAccessory
        val sideInset = if (count > 4) 15f else 24f
        val spacing: Float? = if (isFlexible) null else 32f
        val padding = if (isFlexible) 12f else 0f
        val gapCount = max(count - 1, 0).toFloat()

        var itemLengths = fittedItemWidths.map { max(SYSTEM_ITEM_THICKNESS, it + padding) }

        // The bar's length: the ideal hugged length, clamped to the available one.
        val barLength: Float
        if (spacing != null) {
            val ideal = roundToScale(sideInset * 2f + gapCount * spacing + count * (itemLengths.maxOrNull() ?: 0f))
            barLength = min(max(ideal, 0f), availableLength)
        } else {
            barLength = availableLength
        }

        val initialItemsLength = barLength - sideInset * 2f
        var totalLength = itemLengths.sum()
        val clampedMaxLength = min(max(itemLengths.maxOrNull() ?: 0f, 0f), initialItemsLength)
        val equalLength = (initialItemsLength - gapCount * (spacing ?: 2f)) / count
        val fittedLength = min(clampedMaxLength, equalLength)
        var contentInset = sideInset
        var itemsLength = initialItemsLength
        if (spacing != null) {
            itemLengths = List(count) { fittedLength }
            totalLength = fittedLength * count
        } else {
            var usesEqualLengths: Boolean
            var cappedInset: Float? = null
            if (gapCount > 0f && (initialItemsLength - totalLength) / gapCount < 14f) {
                usesEqualLengths = false
                cappedInset = 14f
            } else if (SYSTEM_ITEM_THICKNESS >= clampedMaxLength) {
                usesEqualLengths = true
            } else {
                usesEqualLengths = clampedMaxLength <= equalLength
                cappedInset = 18f
            }
            if (cappedInset != null) {
                contentInset = min(sideInset, cappedInset)
                itemsLength = barLength - contentInset * 2f
            }
            if (usesEqualLengths) {
                val length =
                    if (count < 2) equalLength
                    else max(fittedLength, itemsLength / count - (contentInset - INNER_INSET))
                itemLengths = List(count) { length }
                totalLength = length * count
            } else if (totalLength < itemsLength) {
                val factor = itemsLength / totalLength
                itemLengths = itemLengths.map { it * factor }
                totalLength = itemsLength
            }
        }
        // Overflow comes off every item evenly, even below the minimum length: UIKit's branch
        // meant to spare the items at the minimum never runs.
        val overflow = totalLength - itemsLength + (spacing?.let { gapCount * it } ?: 0f)
        if (overflow > 0f) {
            val reduction = overflow / count
            itemLengths = itemLengths.map { it - reduction }
            totalLength = itemsLength
        }
        val gap = if (gapCount > 0f) (spacing ?: ((itemsLength - totalLength) / gapCount)) else 0f
        // Every item reaches this far past its content on both sides (`_UITabButton.contentOutset`).
        val outset = contentInset - INNER_INSET

        var position = contentInset
        val frames = itemLengths.map { length ->
            val frame = ItemFrame(position - outset, INNER_INSET, length + outset * 2f, SYSTEM_ITEM_THICKNESS)
            position += length + gap
            frame
        }
        return Result(barLength, SYSTEM_BAR_THICKNESS, frames)
    }

    /**
     * `tabBarLensSelectionFrame`: the selected pill, grown by the inner inset along the axis and
     * always the bar's full thickness across it.
     */
    fun lensSelectionFrame(barWidth: Float, barHeight: Float, selectedItemFrame: ItemFrame?): ItemFrame {
        var frame = selectedItemFrame
        if (frame == null) {
            return ItemFrame(0f, 0f, ITEM_LENGTH, barHeight)
        }
        if (frame.width < frame.height) {
            val grow = (frame.height * 1.2f - frame.width) * 0.5f
            frame = ItemFrame(frame.x - grow, frame.y, frame.width + grow * 2f, frame.height)
        }
        val origin = (frame.x - INNER_INSET).coerceIn(0f, max(0f, barWidth - (frame.width + INNER_INSET * 2f)))
        return ItemFrame(origin, 0f, frame.width + INNER_INSET * 2f, barHeight)
    }
}
