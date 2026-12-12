package tr.casir.companion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import tr.casir.companion.ui.HandheldDetection
import tr.casir.companion.ui.distanceText
import tr.casir.companion.ui.estimateDistanceCm
import tr.casir.companion.ui.guidanceText
import tr.casir.companion.ui.radarFraction
import tr.casir.companion.ui.targetBearingDeg
import kotlin.math.abs

class HandheldGuidanceTest {
    private fun det(cx: Float, cy: Float, w: Float = 128f, h: Float = 96f) = HandheldDetection(
        x1 = cx - w / 2, y1 = cy - h / 2, x2 = cx + w / 2, y2 = cy + h / 2,
        score = 0.9f, className = "mushroom", species = null,
    )

    @Test
    fun centredIsOrta() {
        val text = guidanceText(det(320f, 320f))
        assertTrue(text, text.startsWith("Mantar ortada,"))
        assertTrue(text, text.endsWith("santimetre."))
    }

    @Test
    fun rightAndLeft() {
        assertTrue(guidanceText(det(500f, 320f)).contains("sağda"))
        assertTrue(guidanceText(det(140f, 320f)).contains("solda"))
    }

    @Test
    fun farAndNearVertical() {
        assertTrue(guidanceText(det(320f, 120f)).contains("ileride"))
        assertTrue(guidanceText(det(320f, 520f)).contains("yakında"))
    }

    @Test
    fun smallerBoxIsFarther() {
        // Same mushroom, tiny box = far away; big box = close.
        assertTrue(estimateDistanceCm(det(320f, 320f, w = 40f)) > estimateDistanceCm(det(320f, 320f, w = 256f)))
        assertEquals(10, estimateDistanceCm(det(320f, 320f, w = 640f)))
    }

    @Test
    fun bearingAheadRightLeftBehind() {
        assertEquals(0f, targetBearingDeg(det(320f, 120f)), 1f)      // top = ahead
        assertEquals(90f, targetBearingDeg(det(520f, 320f)), 1f)     // right
        assertEquals(-90f, targetBearingDeg(det(120f, 320f)), 1f)    // left
        assertEquals(180f, abs(targetBearingDeg(det(320f, 520f))), 1f) // bottom = behind
    }

    @Test
    fun radarFractionClamps() {
        assertEquals(0.12f, radarFraction(10), 0.001f)
        assertEquals(0.5f, radarFraction(100), 0.001f)
        assertEquals(1f, radarFraction(999), 0.001f)
    }

    @Test
    fun distanceTextSwitchesToMetre() {
        assertEquals("50 santimetre", distanceText(50))
        assertTrue(distanceText(120).contains("metre"))
        assertTrue(distanceText(120).contains(","))
    }
}
