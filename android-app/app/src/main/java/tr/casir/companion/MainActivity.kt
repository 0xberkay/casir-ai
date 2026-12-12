package tr.casir.companion

import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import tr.casir.companion.connection.TcpClient
import tr.casir.companion.state.CompanionState
import tr.casir.companion.ui.CameraView
import tr.casir.companion.ui.HandheldDroneView
import tr.casir.companion.ui.CasirColors
import tr.casir.companion.ui.CasirTheme
import tr.casir.companion.ui.FieldMap
import tr.casir.companion.ui.FindList

private const val BRIDGE_PORT = 4242

// Emulator reaches the host PC at 10.0.2.2; a physical phone uses the USB
// `adb reverse` tunnel (tools: android-app/mobile_forward.sh) at 127.0.0.1.
private fun defaultHost(): String {
    val fp = listOf(Build.FINGERPRINT, Build.HARDWARE, Build.MODEL, Build.MANUFACTURER)
        .joinToString(" ").lowercase()
    return if ("sdk" in fp || "emulator" in fp || "ranchu" in fp || "goldfish" in fp) "10.0.2.2" else "127.0.0.1"
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Hackathon demo: never let the screen sleep mid-walk.
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContent {
            CasirTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = CasirColors.Background) {
                    CompanionApp()
                }
            }
        }
    }
}

@Composable
fun CompanionApp() {
    val state = remember { CompanionState() }
    val client = remember(state) { TcpClient(state) }
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("companion", android.content.Context.MODE_PRIVATE) }
    var host by remember { mutableStateOf(prefs.getString("host", null) ?: defaultHost()) }
    var portText by remember { mutableStateOf(prefs.getString("port", null) ?: BRIDGE_PORT.toString()) }
    var tab by remember { mutableIntStateOf(0) }

    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        // Header: logo + title + live pill
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
            Image(
                painter = painterResource(R.drawable.ic_launcher_foreground),
                contentDescription = null,
                modifier = Modifier.size(38.dp),
            )
            Text(
                "ÇAŞIR AI",
                fontSize = 24.sp, fontWeight = FontWeight.Black, color = CasirColors.OnDark,
                modifier = Modifier.weight(1f).padding(start = 10.dp),
            )
            StatusPill(connected = state.connected)
        }

        // Connection card
        Surface(
            color = CasirColors.Surface,
            shape = RoundedCornerShape(22.dp),
            modifier = Modifier.fillMaxWidth().padding(top = 14.dp)
                .border(1.dp, CasirColors.Line, RoundedCornerShape(22.dp)),
        ) {
            Column(modifier = Modifier.padding(14.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    val fieldColors = OutlinedTextFieldDefaults.colors(
                        focusedTextColor = CasirColors.OnDark,
                        unfocusedTextColor = CasirColors.OnDark,
                        focusedBorderColor = CasirColors.Lime,
                        unfocusedBorderColor = CasirColors.Line,
                        focusedContainerColor = CasirColors.Background,
                        unfocusedContainerColor = CasirColors.Background,
                        focusedLabelColor = CasirColors.Leaf,
                        unfocusedLabelColor = CasirColors.Muted,
                    )
                    OutlinedTextField(
                        value = host,
                        onValueChange = { host = it },
                        label = { Text("PC IP") },
                        singleLine = true,
                        shape = RoundedCornerShape(14.dp),
                        colors = fieldColors,
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedTextField(
                        value = portText,
                        onValueChange = { portText = it.filter { c -> c.isDigit() } },
                        label = { Text("Port") },
                        singleLine = true,
                        shape = RoundedCornerShape(14.dp),
                        colors = fieldColors,
                        modifier = Modifier.padding(start = 8.dp).width(84.dp),
                    )
                    Button(
                        onClick = {
                            val port = portText.toIntOrNull() ?: BRIDGE_PORT
                            if (state.connected) client.disconnect() else {
                                prefs.edit().putString("host", host.trim()).putString("port", port.toString()).apply()
                                client.connect(host.trim(), port)
                            }
                        },
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = CasirColors.Lime, contentColor = CasirColors.DarkText,
                        ),
                        modifier = Modifier.padding(start = 8.dp).height(56.dp),
                    ) {
                        Text(
                            if (state.connected) "Kes" else "Bağlan",
                            fontWeight = FontWeight.ExtraBold, fontSize = 15.sp,
                        )
                    }
                }
                // Fixed 2-line slot: status text length must not resize the card (layout jumps).
                Text(
                    text = state.status,
                    fontSize = 13.sp, color = CasirColors.Muted,
                    maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 10.dp).heightIn(min = 36.dp),
                )
            }
        }

        // Segmented tabs
        Surface(
            color = CasirColors.Surface,
            shape = RoundedCornerShape(18.dp),
            modifier = Modifier.fillMaxWidth().padding(top = 12.dp)
                .border(1.dp, CasirColors.Line, RoundedCornerShape(18.dp)),
        ) {
            Row(modifier = Modifier.padding(5.dp)) {
                listOf("El Dronu", "Kamera", "Harita", "Liste (${state.finds.size})").forEachIndexed { index, label ->
                    val selected = tab == index
                    Box(
                        modifier = Modifier.weight(1f).clip(RoundedCornerShape(13.dp))
                            .background(if (selected) CasirColors.Lime else Color.Transparent)
                            .clickable { tab = index }
                            .padding(vertical = 10.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            label,
                            fontSize = 14.sp,
                            fontWeight = if (selected) FontWeight.ExtraBold else FontWeight.SemiBold,
                            color = if (selected) CasirColors.DarkText else CasirColors.Muted,
                        )
                    }
                }
            }
        }

        // Content
        Box(modifier = Modifier.fillMaxWidth().weight(1f).padding(top = 12.dp)) {
            when (tab) {
                0 -> HandheldDroneView()
                1 -> CameraView(state) { source -> client.selectCamera(source) }
                2 -> FieldMap(state)
                else -> FindList(state) { tab = 2 }
            }
        }
    }
}

@Composable
private fun StatusPill(connected: Boolean) {
    val color = if (connected) CasirColors.Leaf else CasirColors.Danger
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.clip(CircleShape).background(CasirColors.Surface)
            .border(1.dp, CasirColors.Line, CircleShape)
            .padding(horizontal = 11.dp, vertical = 6.dp),
    ) {
        Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(color))
        Text(
            if (connected) " CANLI" else " ÇEVRİM DIŞI",
            fontSize = 11.sp, fontWeight = FontWeight.Bold, color = color,
        )
    }
}
