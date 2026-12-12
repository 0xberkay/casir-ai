package tr.casir.companion.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import tr.casir.companion.state.CompanionState
import tr.casir.companion.state.MushroomFind
import java.util.Locale

@Composable
fun FindList(state: CompanionState, onSelect: (MushroomFind) -> Unit) {
    // Tapping a mushroom opens its own close-up photo first; the map is one
    // explicit button away inside that dialog (not a silent jump).
    var detailId by remember { mutableStateOf<Int?>(null) }
    if (state.finds.isEmpty()) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(
                    modifier = Modifier.size(76.dp).clip(CircleShape)
                        .background(CasirColors.Surface)
                        .border(1.dp, CasirColors.Line, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        modifier = Modifier.size(18.dp).clip(CircleShape)
                            .background(CasirColors.Lime)
                            .border(3.dp, CasirColors.Surface, CircleShape),
                    )
                }
                Text(
                    "Henüz onaylı mantar yok",
                    fontSize = 17.sp, fontWeight = FontWeight.Bold, color = CasirColors.OnDark,
                    modifier = Modifier.padding(top = 16.dp),
                )
                Text(
                    "Godot'ta arama çalıştıkça pinler buraya düşecek.",
                    fontSize = 13.sp, color = CasirColors.Muted, textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 6.dp, start = 24.dp, end = 24.dp),
                )
            }
        }
        return
    }
    LazyColumn(
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(state.finds.asReversed(), key = { it.id }) { find ->
            val selected = find.id == state.selectedFindId
            Surface(
                color = if (selected) CasirColors.SurfaceAlt else CasirColors.Surface,
                shape = RoundedCornerShape(18.dp),
                modifier = Modifier.fillMaxWidth()
                    .border(
                        if (selected) 1.5.dp else 1.dp,
                        if (selected) CasirColors.Lime else CasirColors.Line,
                        RoundedCornerShape(18.dp),
                    )
                    .clickable { state.selectedFindId = find.id; detailId = find.id },
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 13.dp),
                ) {
                    // The mushroom's own photo when the drone has looked at it
                    // up close; the number badge before that arrives.
                    if (find.closeup != null) {
                        Image(
                            bitmap = find.closeup.asImageBitmap(),
                            contentDescription = "Mantar #${find.id} yakın çekim",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.size(52.dp).clip(RoundedCornerShape(12.dp))
                                .border(if (selected) 1.5.dp else 1.dp,
                                    if (selected) CasirColors.Lime else CasirColors.Line,
                                    RoundedCornerShape(12.dp)),
                        )
                    } else {
                        Box(
                            modifier = Modifier.size(44.dp).clip(CircleShape)
                                .background(if (selected) CasirColors.Lime else CasirColors.SurfaceAlt),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                "${find.id}",
                                fontSize = 17.sp, fontWeight = FontWeight.Black,
                                color = if (selected) CasirColors.DarkText else CasirColors.Lime,
                            )
                        }
                    }
                    Column(modifier = Modifier.padding(start = 13.dp).weight(1f)) {
                        Text(
                            "Mantar #${find.id}",
                            fontSize = 16.sp, fontWeight = FontWeight.Bold, color = CasirColors.OnDark,
                        )
                        Text(
                            String.format(
                                Locale.getDefault(), "X %.2f · Z %.2f · Bölge %d · %d gözlem",
                                find.x, find.z, find.zone + 1, find.observations,
                            ),
                            fontSize = 12.5.sp, color = CasirColors.Muted,
                            modifier = Modifier.padding(top = 2.dp),
                        )
                    }
                    Box(
                        modifier = Modifier.clip(CircleShape)
                            .background(CasirColors.Lime.copy(alpha = 0.16f))
                            .border(1.dp, CasirColors.Lime.copy(alpha = 0.45f), CircleShape)
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            "%${(find.confidence * 100).toInt()}",
                            fontSize = 13.sp, fontWeight = FontWeight.ExtraBold, color = CasirColors.Lime,
                        )
                    }
                }
            }
        }
    }

    // Close-up detail: the mushroom's own photo, full-screen-ish, first thing.
    val detail = state.finds.firstOrNull { it.id == detailId }
    if (detail != null) {
        Dialog(onDismissRequest = { detailId = null }) {
            Surface(color = CasirColors.Surface, shape = RoundedCornerShape(20.dp)) {
                Column(modifier = Modifier.padding(16.dp)) {
                    Text(
                        "Mantar #${detail.id}",
                        fontSize = 19.sp, fontWeight = FontWeight.Black, color = CasirColors.OnDark,
                    )
                    if (detail.closeup != null) {
                        Image(
                            bitmap = detail.closeup.asImageBitmap(),
                            contentDescription = "Mantar #${detail.id} yakın çekim",
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxWidth().aspectRatio(1f).padding(top = 12.dp)
                                .clip(RoundedCornerShape(14.dp)).background(CasirColors.SurfaceAlt),
                        )
                    } else {
                        Box(
                            modifier = Modifier.fillMaxWidth().height(180.dp).padding(top = 12.dp)
                                .clip(RoundedCornerShape(14.dp)).background(CasirColors.SurfaceAlt),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                "Yakın çekim henüz gelmedi\nDron bu mantara yakından bakınca resmi buraya düşecek.",
                                fontSize = 13.sp, color = CasirColors.Muted, textAlign = TextAlign.Center,
                                modifier = Modifier.padding(horizontal = 20.dp),
                            )
                        }
                    }
                    Text(
                        String.format(
                            Locale.getDefault(), "X %.2f · Z %.2f · Bölge %d · %d gözlem · güven %%%d",
                            detail.x, detail.z, detail.zone + 1, detail.observations,
                            (detail.confidence * 100).toInt(),
                        ),
                        fontSize = 13.sp, color = CasirColors.Muted,
                        modifier = Modifier.padding(top = 12.dp),
                    )
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.padding(top = 14.dp),
                    ) {
                        Button(
                            onClick = { detailId = null; onSelect(detail) },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = CasirColors.Lime, contentColor = CasirColors.DarkText,
                            ),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.weight(1f),
                        ) {
                            Text("Haritada göster", fontWeight = FontWeight.ExtraBold)
                        }
                        TextButton(onClick = { detailId = null }) {
                            Text("Kapat", color = Color.White, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
    }
}
