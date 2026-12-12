package tr.casir.companion.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import tr.casir.companion.state.CompanionState

@Composable
fun CameraView(state: CompanionState, onSelectSource: (String) -> Unit) {
    Box(
        modifier = Modifier.fillMaxSize().clip(RoundedCornerShape(22.dp))
            .background(Color.Black)
            .border(1.dp, CasirColors.Line, RoundedCornerShape(22.dp)),
    ) {
        val bitmap = state.latestFrame
        val imageBitmap = androidx.compose.runtime.remember(bitmap) { bitmap?.asImageBitmap() }
        // Pinch / double-tap zoom so a mushroom in the feed can be inspected
        // up close on the phone (the drone frame itself is only 640 px).
        var zoomScale by remember { mutableFloatStateOf(1f) }
        var zoomPan by remember { mutableStateOf(Offset.Zero) }
        if (bitmap != null && imageBitmap != null) {
            Image(
                bitmap = imageBitmap,
                contentDescription = "Dron kamerası",
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize()
                    .graphicsLayer {
                        scaleX = zoomScale
                        scaleY = zoomScale
                        translationX = zoomPan.x
                        translationY = zoomPan.y
                    }
                    .pointerInput(Unit) {
                        detectTransformGestures { _, panChange, zoomChange, _ ->
                            zoomScale = (zoomScale * zoomChange).coerceIn(1f, 5f)
                            if (zoomScale <= 1f) {
                                zoomPan = Offset.Zero
                            } else {
                                val maxX = size.width * (zoomScale - 1f) / 2f
                                val maxY = size.height * (zoomScale - 1f) / 2f
                                zoomPan = Offset(
                                    (zoomPan.x + panChange.x).coerceIn(-maxX, maxX),
                                    (zoomPan.y + panChange.y).coerceIn(-maxY, maxY),
                                )
                            }
                        }
                    }
                    .pointerInput(Unit) {
                        detectTapGestures(
                            onDoubleTap = {
                                if (zoomScale > 1f) {
                                    zoomScale = 1f
                                    zoomPan = Offset.Zero
                                } else {
                                    zoomScale = 2.5f
                                }
                            },
                        )
                    },
            )
            if (zoomScale > 1f) {
                Text(
                    "×${"%.1f".format(zoomScale)} yakınlaştırma · çift dokun: sıfırla",
                    fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Color.White,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(12.dp)
                        .clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
            // Live chip over the feed
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.align(Alignment.TopStart).padding(12.dp)
                    .clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                    .padding(horizontal = 11.dp, vertical = 6.dp),
            ) {
                Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(CasirColors.Leaf))
                Text(
                    " CANLI · kare ${state.frameSeq}",
                    fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Color.White,
                )
            }
        } else {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.align(Alignment.Center).padding(24.dp),
            ) {
                // Camera-eye motif: outer ring + lens dot
                Canvas(modifier = Modifier.size(92.dp)) {
                    drawCircle(CasirColors.Line, radius = size.minDimension / 2f)
                    drawCircle(CasirColors.SurfaceAlt, radius = size.minDimension / 2f - 3.dp.toPx())
                    drawCircle(CasirColors.Lime, radius = size.minDimension * 0.20f, center = center)
                    drawCircle(
                        CasirColors.Leaf, radius = size.minDimension * 0.32f, center = center,
                        style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2.dp.toPx()),
                    )
                    // corners
                    drawLine(CasirColors.Lime, Offset(0f, size.height * 0.22f), Offset(0f, 0f), strokeWidth = 3.dp.toPx())
                    drawLine(CasirColors.Lime, Offset(0f, 0f), Offset(size.width * 0.22f, 0f), strokeWidth = 3.dp.toPx())
                    drawLine(CasirColors.Lime, Offset(size.width, size.height * 0.78f), Offset(size.width, size.height), strokeWidth = 3.dp.toPx())
                    drawLine(CasirColors.Lime, Offset(size.width, size.height), Offset(size.width * 0.78f, size.height), strokeWidth = 3.dp.toPx())
                }
                Text(
                    "Kamera karesi bekleniyor",
                    fontSize = 18.sp, fontWeight = FontWeight.Bold, color = CasirColors.OnDark,
                    modifier = Modifier.padding(top = 18.dp),
                )
                Text(
                    if (state.connected)
                        "Godot ekranı birazdan akar; dron AI karesi\notonom aramada (F11) gelir."
                    else
                        "Önce Bağlan'a dokunun\nkareler buraya canlı akar.",
                    fontSize = 13.sp, color = CasirColors.Muted, textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 6.dp),
                )
            }
        }

        // Source selector: drone AI capture vs. the Godot window as seen
        Row(
            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp),
            modifier = Modifier.align(Alignment.TopEnd).padding(12.dp),
        ) {
            SourceChip("Dron (AI)", state.cameraSource == "survey") { onSelectSource("survey") }
            SourceChip("Godot ekranı", state.cameraSource == "main") { onSelectSource("main") }
        }

        // Bottom gradient + status (always visible, like a camera HUD)
        Box(
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(96.dp)
                .background(
                    Brush.verticalGradient(
                        listOf(Color.Transparent, Color.Black.copy(alpha = 0.78f)),
                    ),
                ),
        )
        Text(
            text = state.status,
            fontSize = 13.sp, color = Color.White, fontWeight = FontWeight.SemiBold,
            maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
            modifier = Modifier.align(Alignment.BottomStart)
                .padding(horizontal = 14.dp, vertical = 12.dp)
                .heightIn(min = 36.dp),
        )
    }
}

@Composable
private fun SourceChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier.clip(RoundedCornerShape(50))
            .background(if (selected) CasirColors.Lime else Color.Black.copy(alpha = 0.55f))
            .clickable { onClick() }
            .padding(horizontal = 12.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            color = if (selected) CasirColors.DarkText else Color.White,
        )
    }
}
