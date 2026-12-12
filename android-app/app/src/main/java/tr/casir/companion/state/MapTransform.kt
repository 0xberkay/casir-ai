package tr.casir.companion.state

/** Mirrors ZoneMap.to_map() in the Godot project: world (x, z) -> map fraction (0..1). */
object MapTransform {
    fun fraction(value: Double, origin: Double, sizeM: Double): Float {
        if (sizeM <= 0.0) return 0f
        return ((value - origin) / sizeM).coerceIn(0.0, 1.0).toFloat()
    }

    /** Returns (fx, fz) fractions of the map view for a world point. */
    fun point(x: Double, z: Double, originX: Double, originY: Double, widthM: Double, depthM: Double): Pair<Float, Float> =
        fraction(x, originX, widthM) to fraction(z, originY, depthM)
}
