package tr.casir.companion.state

import android.graphics.Bitmap
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

data class MushroomFind(
    val id: Int,
    val x: Double,
    val y: Double,
    val z: Double,
    val confidence: Double,
    val zone: Int,
    val observations: Int,
    /** The mushroom's own close-up photo from the drone's inspect pass. */
    val closeup: Bitmap? = null,
)

class CompanionState {
    var connected by mutableStateOf(false)
    var status by mutableStateOf("Bağlı değil")
    var frameSeq by mutableIntStateOf(0)
    /** "survey" = drone capture camera (YOLO boxes), "main" = Godot window as seen. */
    var cameraSource by mutableStateOf("survey")
    var latestFrame by mutableStateOf<Bitmap?>(null)
    var terrainBitmap by mutableStateOf<Bitmap?>(null)
    var originX by mutableStateOf(0.0)
    var originY by mutableStateOf(0.0)
    var widthM by mutableStateOf(0.0)
    var depthM by mutableStateOf(0.0)

    // Drone pose on the sim map (x, z world metres + yaw radians, Godot convention).
    var hasDrone by mutableStateOf(false)
    var droneX by mutableStateOf(0.0)
    var droneZ by mutableStateOf(0.0)
    var droneYaw by mutableStateOf(0.0f)

    val finds = mutableStateListOf<MushroomFind>()
    var selectedFindId by mutableStateOf<Int?>(null)

    private var nextId = 1

    // A close-up can arrive just before its find is confirmed; keep the latest
    // one so applyFind can attach it when the find lands (same 0.24 m merge).
    private var pendingCloseup: Bitmap? = null
    private var pendingX = 0.0
    private var pendingZ = 0.0

    private fun pendingNear(x: Double, z: Double): Bitmap? {
        val bmp = pendingCloseup ?: return null
        val dx = pendingX - x
        val dz = pendingZ - z
        return if (dx * dx + dz * dz < 0.24 * 0.24) bmp else null
    }

    fun applyCloseup(x: Double, z: Double, bitmap: Bitmap) {
        pendingCloseup = bitmap
        pendingX = x
        pendingZ = z
        val index = finds.indexOfFirst {
            val dx = it.x - x
            val dz = it.z - z
            dx * dx + dz * dz < 0.24 * 0.24
        }
        if (index >= 0) finds[index] = finds[index].copy(closeup = bitmap)
    }

    /** True only for a genuinely new find (never for a merge or a reconnect replay). */
    fun applyFind(x: Double, y: Double, z: Double, confidence: Double, zone: Int, observations: Int): Boolean {
        // Godot only sends confirmed, unique finds; merge near-duplicates defensively (0.24 m).
        val existing = finds.indexOfFirst {
            val dx = it.x - x
            val dz = it.z - z
            dx * dx + dz * dz < 0.24 * 0.24
        }
        if (existing >= 0) {
            val current = finds[existing]
            val mergedConfidence = maxOf(current.confidence, confidence)
            // Identical replay (e.g. bridge re-sends on reconnect): no state write,
            // so the UI doesn't recompose in a flood.
            if (current.x == x && current.z == z && current.confidence == mergedConfidence &&
                current.observations == observations && selectedFindId == current.id
            ) {
                return false
            }
            finds[existing] = current.copy(
                x = x, y = y, z = z,
                confidence = mergedConfidence,
                observations = observations,
                closeup = current.closeup ?: pendingNear(x, z),
            )
            selectedFindId = current.id
            return false
        }
        val find = MushroomFind(nextId++, x, y, z, confidence, zone, observations, pendingNear(x, z))
        finds.add(find)
        selectedFindId = find.id
        return true
    }
}
