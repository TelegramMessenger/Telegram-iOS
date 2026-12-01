package org.telegram.android.ui.components

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

/**
 * A message bubble, as `ChatMessageBubbleImages.swift` draws it.
 *
 * The iOS bubble is a 33pt square with four independently rounded corners plus a tail: a
 * 27×17 ellipse whose lower half is filled and whose upper half is cut away again, which is
 * what leaves the small pointed tip on the chat's side. `messageBubbleArguments` decides the
 * corners for a lone message (all four at the main radius) and for merged neighbours (the
 * facing corners drop to the auxiliary radius, 8pt against the 16pt main one).
 *
 * The tail is 6pt wide and reaches 8.5pt up the bubble's side, so it never changes with the
 * bubble's height: it is the same shape UIKit stretches.
 */
/**
 * The bubble outline: rounded corners plus the optional tail on the given side.
 *
 * @param tailOnStart the tail is on the leading edge (an incoming message in a left-to-right
 *   layout), matching `messageBubbleArguments`' mirroring for incoming bubbles.
 */
class MessageBubbleShape(
    private val topStart: Dp,
    private val topEnd: Dp,
    private val bottomStart: Dp,
    private val bottomEnd: Dp,
    private val tailOnStart: Boolean,
    private val hasTail: Boolean,
) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val leftToRight = layoutDirection == LayoutDirection.Ltr
        val tailLeft = if (leftToRight) tailOnStart else !tailOnStart

        val topStartPx = with(density) { if (leftToRight) topStart.toPx() else topEnd.toPx() }
        val topEndPx = with(density) { if (leftToRight) topEnd.toPx() else topStart.toPx() }
        val bottomStartPx = with(density) { if (leftToRight) bottomStart.toPx() else bottomEnd.toPx() }
        val bottomEndPx = with(density) { if (leftToRight) bottomEnd.toPx() else bottomStart.toPx() }
        val tailColumn = with(density) { TAIL_WIDTH.toPx() }

        // `messageBubbleImage`: the body is the 33pt square and the tail lives in the extra
        // 6pt column beside it, so the content never runs under the tail.
        val bodyLeft = if (hasTail && tailLeft) tailColumn else 0f
        val bodyRight = if (hasTail && !tailLeft) size.width - tailColumn else size.width
        val h = size.height

        val path = Path()
        path.moveTo(bodyLeft + topStartPx, 0f)
        path.lineTo(bodyRight - topEndPx, 0f)
        path.arcTo(Rect(bodyRight - topEndPx * 2f, 0f, bodyRight, topEndPx * 2f), 270f, 90f, false)
        path.lineTo(bodyRight, h - bottomEndPx)
        path.arcTo(Rect(bodyRight - bottomEndPx * 2f, h - bottomEndPx * 2f, bodyRight, h), 0f, 90f, false)
        path.lineTo(bodyLeft + bottomStartPx, h)
        path.arcTo(Rect(bodyLeft, h - bottomStartPx * 2f, bodyLeft + bottomStartPx * 2f, h), 90f, 90f, false)
        path.lineTo(bodyLeft, topStartPx)
        path.arcTo(Rect(bodyLeft, 0f, bodyLeft + topStartPx * 2f, topStartPx * 2f), 180f, 90f, false)
        path.close()

        if (hasTail) {
            // The `bottomEllipse` (27×17 at 24,16 in the 33pt square) fills the space the
            // rounded corner leaves open: the fill runs from the corner's end on the bottom
            // edge out to a tip 6pt past the body and back up the outer curve to where the
            // corner starts, so the tail joins the body without a seam.
            val radius = if (tailLeft) bottomStartPx else bottomEndPx
            val outer = if (tailLeft) bodyLeft else bodyRight
            val direction = if (tailLeft) -1f else 1f
            val tipX = outer + direction * tailColumn
            val arcStartX = outer - direction * radius
            val tail = Path().apply {
                moveTo(arcStartX, h)
                lineTo(tipX, h)
                quadraticBezierTo(
                    outer + direction * tailColumn * 0.4f,
                    h - radius * 0.6f,
                    outer,
                    h - radius,
                )
                close()
            }
            path.op(path, tail, androidx.compose.ui.graphics.PathOperation.Union)
        }
        return Outline.Generic(path)
    }

    companion object {
        /**
         * The tail's own column beside the body: `innerSize` is 33 + 6 wide and
         * `contentInsets.left` is 6, so the text starts past it.
         */
        val TAIL_WIDTH: Dp = 6.dp

        /** The visible tip's height (the `bottomEllipse` is 17pt tall, half of it filled). */
        val TAIL_RISE: Dp = 8.5.dp

        /** The main radius (`PresentationChatBubbleSettings.default.mainRadius`). */
        val MAIN_RADIUS: Dp = 16.dp

        /** The auxiliary radius, used where bubbles merge. */
        val AUXILIARY_RADIUS: Dp = 8.dp

        /**
         * A bubble in a run, from the three `messageBubbleArguments` cases that matter:
         * a bubble with a neighbour above merges its top seam corner (and keeps the tail);
         * one with a neighbour below merges its bottom seam corner and drops the tail; one
         * alone keeps all four main corners and the tail.
         *
         * The seam is the chat's side of the bubble: the right edge for outgoing messages,
         * the left for incoming ones.
         */
        private fun shape(
            incoming: Boolean,
            above: Boolean,
            below: Boolean,
            tail: Boolean,
        ): MessageBubbleShape {
            val seam = AUXILIARY_RADIUS
            val open = MAIN_RADIUS
            // Start = the left edge, end = the right edge; incoming bubbles merge on the left.
            val topStart = if (incoming && above) seam else open
            val topEnd = if (!incoming && above) seam else open
            val bottomStart = if (incoming && below) seam else open
            val bottomEnd = if (!incoming && below) seam else open
            return MessageBubbleShape(
                topStart = topStart,
                topEnd = topEnd,
                bottomStart = bottomStart,
                bottomEnd = bottomEnd,
                tailOnStart = incoming,
                hasTail = tail,
            )
        }

        /** `.none`: a message on its own — four main corners and the tail. */
        fun single(incoming: Boolean): MessageBubbleShape = shape(incoming, above = false, below = false, tail = true)

        /** The bubble has one below it: its bottom seam corner merges and it carries no tail. */
        fun hasBelow(incoming: Boolean): MessageBubbleShape = shape(incoming, above = false, below = true, tail = false)

        /** The bubble has one above it: its top seam corner merges and it keeps the tail. */
        fun hasAbove(incoming: Boolean): MessageBubbleShape = shape(incoming, above = true, below = false, tail = true)

        /** `.both`: a middle bubble — both seam corners merge, no tail. */
        fun hasBoth(incoming: Boolean): MessageBubbleShape = shape(incoming, above = true, below = true, tail = false)
    }
}
