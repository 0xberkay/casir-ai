package tr.casir.companion.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import tr.casir.companion.state.CompanionState
import tr.casir.companion.state.MapTransform
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

@Composable
fun FieldMap(state: CompanionState) {
    val newestId = state.finds.lastOrNull()?.id
    val showDrone = state.hasDrone
    // Drop animation for the newest pin ("koordinat düşüklüğü" hissi).
    val drop = remember(newestId) { Animatable(-56f) }
    LaunchedEffect(newestId) {
        if (newestId != null) {
            drop.snapTo(-56f)
            drop.animateTo(0f, animationSpec = spring(dampingRatio = Spring.DampingRatioMediumBouncy, stiffness = Spring.StiffnessLow))
        }
    }

    // Terrain pre-scaled once per canvas size: per-redraw scaling caused visible flicker.
    var canvasSize by remember { mutableStateOf(androidx.compose.ui.unit.IntSize.Zero) }
    val terrainBitmap = state.terrainBitmap
    val scaledTerrain = remember(terrainBitmap, canvasSize) {
        val bmp = terrainBitmap
        if (bmp != null && canvasSize.width > 0) {
            android.graphics.Bitmap.createScaledBitmap(bmp, canvasSize.width, canvasSize.height, true)
                .asImageBitmap()
        } else {
            bmp?.asImageBitmap()
        }
    }

    Box(
        modifier = Modifier.fillMaxSize()
            .onSizeChanged { canvasSize = it }
            .clip(androidx.compose.foundation.shape.RoundedCornerShape(22.dp))
            .border(1.dp, CasirColors.Line, androidx.compose.foundation.shape.RoundedCornerShape(22.dp))
            .pointerInput(state.finds.size, state.widthM, state.depthM) {
            detectTapGestures { tap ->
                var bestId: Int? = null
                var bestDist = Float.MAX_VALUE
                for (find in state.finds) {
                    val (fx, fz) = MapTransform.point(
                        find.x, find.z, state.originX, state.originY, state.widthM, state.depthM,
                    )
                    val pos = Offset(fx * size.width, fz * size.height)
                    val d = hypot(pos.x - tap.x, pos.y - tap.y)
                    if (d < bestDist) { bestDist = d; bestId = find.id }
                }
                if (bestId != null && bestDist < 64f) state.selectedFindId = bestId
            }
        },
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            if (scaledTerrain != null) {
                drawImage(scaledTerrain)
            } else {
                drawRect(Color(0xFF2E4A22), size = size)
            }
            for (find in state.finds) {
                val (fx, fz) = MapTransform.point(
                    find.x, find.z, state.originX, state.originY, state.widthM, state.depthM,
                )
                val selected = find.id == state.selectedFindId
                val radius = if (selected) 15f else 10f
                val dy = if (find.id == newestId) drop.value else 0f
                val center = Offset(fx * size.width, fz * size.height + dy)
                drawCircle(Color(0xFFF6FF5C), radius = radius, center = center)
                drawCircle(Color.White, radius = radius, center = center, style = Stroke(width = 3f))
                drawCircle(Color(0xFF223311), radius = radius * 0.38f, center = center)
            }
            if (showDrone && state.widthM > 0.0) {
                val (fx, fz) = MapTransform.point(
                    state.droneX, state.droneZ, state.originX, state.originY, state.widthM, state.depthM,
                )
                val c = Offset(fx * size.width, fz * size.height)
                // Same heading convention as the Godot minimap: (sin yaw, cos yaw) in map space.
                val heading = Offset(sin(state.droneYaw), cos(state.droneYaw))
                drawLine(Color.White, c, c + heading * 30f, strokeWidth = 4f, cap = StrokeCap.Round)
                drawCircle(Color(0xFFFF4F9A), radius = 10f, center = c)
                drawCircle(Color.White, radius = 10f, center = c, style = Stroke(width = 2.5f))
                drawCircle(Color(0xFF223311), radius = 3.5f, center = c)
            }
        }
        // North chip (map -z is up, same convention as the Godot minimap)
        Box(
            modifier = Modifier.align(Alignment.TopEnd).padding(12.dp)
                .clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                .padding(horizontal = 10.dp, vertical = 5.dp),
        ) {
            Text("K ↑", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = Color.White)
        }
        // Legend chips
        androidx.compose.foundation.layout.Column(
            verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp),
            modifier = Modifier.align(Alignment.BottomStart).padding(12.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                    .padding(horizontal = 11.dp, vertical = 7.dp),
            ) {
                Box(
                    modifier = Modifier.size(10.dp).clip(CircleShape)
                        .background(Color(0xFFF6FF5C))
                        .border(1.5.dp, Color.White, CircleShape),
                )
                Text(
                    " Onaylı mantar · ${state.finds.size}",
                    fontSize = 12.sp, color = Color.White, fontWeight = FontWeight.SemiBold,
                )
            }
            if (showDrone) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                        .padding(horizontal = 11.dp, vertical = 7.dp),
                ) {
                    Box(
                        modifier = Modifier.size(10.dp).clip(CircleShape)
                            .background(Color(0xFFFF4F9A))
                            .border(1.5.dp, Color.White, CircleShape),
                    )
                    Text(
                        " Dron",
                        fontSize = 12.sp, color = Color.White, fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }
    }
}
