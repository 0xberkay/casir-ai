package tr.casir.companion

import org.junit.Assert.assertEquals
import org.junit.Test
import tr.casir.companion.state.MapTransform

class MapTransformTest {
    @Test
    fun originIsZeroFraction() {
        val (fx, fz) = MapTransform.point(-250.0, -250.0, -250.0, -250.0, 500.0, 500.0)
        assertEquals(0f, fx, 0.001f)
        assertEquals(0f, fz, 0.001f)
    }

    @Test
    fun centerIsHalf() {
        val (fx, fz) = MapTransform.point(0.0, 0.0, -250.0, -250.0, 500.0, 500.0)
        assertEquals(0.5f, fx, 0.001f)
        assertEquals(0.5f, fz, 0.001f)
    }

    @Test
    fun outOfRangeClamps() {
        assertEquals(1f, MapTransform.fraction(999.0, -250.0, 500.0), 0.001f)
        assertEquals(0f, MapTransform.fraction(-999.0, -250.0, 500.0), 0.001f)
        assertEquals(0f, MapTransform.fraction(0.0, 0.0, 0.0), 0.001f)
    }
}
