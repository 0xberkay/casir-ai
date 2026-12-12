package tr.casir.companion.ui

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.Paint
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.speech.tts.TextToSpeech
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.Surface
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.AspectRatio
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min

private const val MODEL_PX = 640
private const val SEND_INTERVAL_MS = 300L
private const val DISPLAY_SCORE = 0.30f
private const val CONFIRM_SCORE = 0.50f

data class HandheldDetection(
    val x1: Float, val y1: Float, val x2: Float, val y2: Float,
    val score: Float, val className: String, val species: String?,
)

data class HandheldFind(
    val id: Int,
    val east: Double?, val north: Double?,
    val score: Float, val label: String,
    val thumb: Bitmap?, val atMs: Long,
)

private val handheldExecutor = Executors.newSingleThreadExecutor()

private fun Context.hasPerm(perm: String) =
    ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED

/** RGBA_8888 analysis planes -> Bitmap, rotation applied. */
private fun imageProxyToBitmap(image: ImageProxy): Bitmap {
    val plane = image.planes[0]
    val w = image.width
    val h = image.height
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    if (plane.rowStride == w * plane.pixelStride) {
        bmp.copyPixelsFromBuffer(plane.buffer)
    } else {
        val bytes = ByteArray(plane.buffer.remaining())
        plane.buffer.get(bytes)
        val pixels = IntArray(w * h)
        for (y in 0 until h) {
            for (x in 0 until w) {
                val i = y * plane.rowStride + x * plane.pixelStride
                pixels[y * w + x] = android.graphics.Color.argb(
                    255, bytes[i].toInt() and 0xff, bytes[i + 1].toInt() and 0xff,
                    bytes[i + 2].toInt() and 0xff,
                )
            }
        }
        bmp.setPixels(pixels, 0, w, 0, 0, w, h)
    }
    val rotation = image.imageInfo.rotationDegrees.toFloat()
    if (rotation == 0f) return bmp
    val matrix = Matrix().apply { postRotate(rotation) }
    val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
    if (rotated !== bmp) bmp.recycle()
    return rotated
}

/** Centre square crop scaled to the model's 640x640 input. */
private fun toModelSquare(src: Bitmap): Bitmap {
    val side = min(src.width, src.height)
    val left = (src.width - side) / 2
    val top = (src.height - side) / 2
    val crop = Bitmap.createBitmap(src, left, top, side, side)
    if (crop !== src) src.recycle()
    if (crop.width == MODEL_PX && crop.height == MODEL_PX) return crop
    val scaled = Bitmap.createScaledBitmap(crop, MODEL_PX, MODEL_PX, true)
    if (scaled !== crop) crop.recycle()
    return scaled
}

private fun cropThumb(src: Bitmap, det: HandheldDetection): Bitmap? = try {
    val l = det.x1.toInt().coerceIn(0, MODEL_PX - 1)
    val t = det.y1.toInt().coerceIn(0, MODEL_PX - 1)
    val w = (det.x2 - det.x1).toInt().coerceIn(1, MODEL_PX - l)
    val h = (det.y2 - det.y1).toInt().coerceIn(1, MODEL_PX - t)
    val crop = Bitmap.createBitmap(src, l, t, w, h).copy(Bitmap.Config.ARGB_8888, false)
    val scaled = Bitmap.createScaledBitmap(crop, 96, 96, true)
    if (scaled !== crop) crop.recycle()
    scaled
} catch (_: Exception) {
    null
}

private data class DetectResult(val detections: List<HandheldDetection>, val inferenceMs: Float)

/** Same contract as Godot's YoloWorker: POST 640x640 JPEG, JSON detections back. */
private fun postDetect(url: String, jpeg: ByteArray): DetectResult {
    val conn = (URL(url).openConnection() as HttpURLConnection).apply {
        requestMethod = "POST"
        connectTimeout = 3_000
        readTimeout = 5_000
        doOutput = true
        setRequestProperty("Content-Type", "image/jpeg")
        setFixedLengthStreamingMode(jpeg.size)
    }
    try {
        conn.outputStream.use { it.write(jpeg) }
        if (conn.responseCode != 200) throw IllegalStateException("HTTP ${conn.responseCode}")
        val body = conn.inputStream.bufferedReader().use { it.readText() }
        val json = JSONObject(body)
        val arr = json.optJSONArray("detections") ?: org.json.JSONArray()
        val out = ArrayList<HandheldDetection>(arr.length())
        for (i in 0 until arr.length()) {
            val d = arr.getJSONObject(i)
            val b = d.getJSONArray("bbox")
            out += HandheldDetection(
                x1 = b.getDouble(0).toFloat(), y1 = b.getDouble(1).toFloat(),
                x2 = b.getDouble(2).toFloat(), y2 = b.getDouble(3).toFloat(),
                score = d.optDouble("score").toFloat(),
                className = d.optString("class_name"),
                species = if (d.has("species")) d.optString("species") else null,
            )
        }
        return DetectResult(out, json.optDouble("inference_ms").toFloat())
    } finally {
        conn.disconnect()
    }
}

/** Throttles frames: at most one request in flight, >=300 ms apart. */
private class FrameAnalyzer(
    private val onFrame: (bitmap640: Bitmap, jpeg: ByteArray, seq: Int) -> Unit,
) : ImageAnalysis.Analyzer {
    @Volatile var active = false
    @Volatile var inFlight = false
    @Volatile private var lastSentMs = 0L
    @Volatile var seq = 0

    override fun analyze(image: ImageProxy) {
        try {
            if (!active || inFlight) return
            val now = System.currentTimeMillis()
            if (now - lastSentMs < SEND_INTERVAL_MS) return
            lastSentMs = now
            inFlight = true
            seq += 1
            val bmp = toModelSquare(imageProxyToBitmap(image))
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
            onFrame(bmp, out.toByteArray(), seq)
        } catch (_: Exception) {
            inFlight = false
        } finally {
            image.close()
        }
    }
}

private class AnalyzerRef {
    var analyzer: FrameAnalyzer? = null
}

/** Voice-guide state shared between the analyzer thread and the UI toggle. */
private class TtsGuide {
    var tts: TextToSpeech? = null
    @Volatile var ready = false
    @Volatile var enabled = true
    var lastText = ""
    var lastMs = 0L
    var lastNoneMs = 0L
}

private const val SQUARE_FOV_DEG = 60f
private const val ASSUMED_CAP_M = 0.10f

/** Distance to the mushroom from its box width (adult cap ~10 cm), rounded to 10 cm. */
fun estimateDistanceCm(det: HandheldDetection): Int {
    val wPx = (det.x2 - det.x1).coerceAtLeast(2f)
    val angularRad = Math.toRadians((wPx / MODEL_PX * SQUARE_FOV_DEG).toDouble())
    val distM = (ASSUMED_CAP_M / 2) / kotlin.math.tan(angularRad / 2)
    val cm = (distM * 100).toInt()
    return ((cm + 5) / 10 * 10).coerceIn(10, 500)
}

fun distanceText(cm: Int): String =
    if (cm < 100) "$cm santimetre"
    else String.format(Locale("tr", "TR"), "%.1f metre", cm / 100f)

/** Spoken guidance: where the mushroom sits in the frame + how far it is. */
fun guidanceText(det: HandheldDetection): String {
    val dx = (det.x1 + det.x2) / 2 - MODEL_PX / 2f
    val dy = (det.y1 + det.y2) / 2 - MODEL_PX / 2f
    val parts = ArrayList<String>()
    parts += when {
        dx > 52f -> "sağda"
        dx < -52f -> "solda"
        else -> "ortada"
    }
    if (dy < -96f) parts += "ileride" else if (dy > 96f) parts += "yakında"
    return "Mantar ${parts.joinToString(" ")}, ${distanceText(estimateDistanceCm(det))}."
}

/**
 * Find-My style bearing to the mushroom: 0° = ahead (top of frame / ileride),
 * +90° = right, -90° = left, ±180° = behind (bottom). Continuous, not bucketed,
 * so the radar arrow tracks the mushroom smoothly as the phone moves.
 */
fun targetBearingDeg(det: HandheldDetection): Float {
    val dx = (det.x1 + det.x2) / 2 - MODEL_PX / 2f
    val dy = (det.y1 + det.y2) / 2 - MODEL_PX / 2f
    return Math.toDegrees(kotlin.math.atan2(dx.toDouble(), -dy.toDouble())).toFloat()
}

/** Radar range: full scale at 2 m, clamped so a just-found mushroom still shows. */
fun radarFraction(distanceCm: Int): Float = (distanceCm / 200f).coerceIn(0.12f, 1f)

/**
 * Find-My style radar: you are the dot in the centre, a big arrow always points
 * at the mushroom and its dot sits on the arrow at the estimated distance
 * (2 m = edge). No target: a radar sweep spins while searching.
 */
@Composable
private fun FindRadar(target: HandheldDetection?) {
    val transition = rememberInfiniteTransition(label = "radar")
    val sweepDeg by transition.animateFloat(
        0f, 360f,
        infiniteRepeatable(tween(2600, easing = LinearEasing)),
        label = "sweep",
    )
    val pulse by transition.animateFloat(
        0f, 1f,
        infiniteRepeatable(tween(900), RepeatMode.Reverse),
        label = "pulse",
    )
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .width(140.dp)
            .clip(RoundedCornerShape(22.dp))
            .background(Color.Black.copy(alpha = 0.55f))
            .border(1.dp, CasirColors.Line, RoundedCornerShape(22.dp))
            .padding(6.dp),
    ) {
        Canvas(modifier = Modifier.size(124.dp)) {
            val center = Offset(size.width / 2, size.height / 2)
            val radius = minOf(size.width, size.height) / 2 - 4.dp.toPx()
            // Range rings + crosshair.
            for (f in listOf(0.34f, 0.67f, 1f)) {
                drawCircle(
                    color = CasirColors.Leaf.copy(alpha = 0.45f),
                    radius = radius * f, center = center,
                    style = Stroke(1.dp.toPx()),
                )
            }
            drawLine(
                CasirColors.Leaf.copy(alpha = 0.3f),
                Offset(center.x, center.y - radius), Offset(center.x, center.y + radius), 1.dp.toPx(),
            )
            drawLine(
                CasirColors.Leaf.copy(alpha = 0.3f),
                Offset(center.x - radius, center.y), Offset(center.x + radius, center.y), 1.dp.toPx(),
            )
            fun dirOf(deg: Float): Offset {
                val r = Math.toRadians(deg.toDouble())
                return Offset(kotlin.math.sin(r).toFloat(), -kotlin.math.cos(r).toFloat())
            }
            if (target == null) {
                val d = dirOf(sweepDeg)
                drawArc(
                    color = CasirColors.Lime.copy(alpha = 0.16f),
                    startAngle = sweepDeg - 90 - 55, sweepAngle = 55f, useCenter = true,
                    topLeft = Offset(center.x - radius, center.y - radius),
                    size = Size(radius * 2, radius * 2),
                )
                drawLine(
                    CasirColors.Lime.copy(alpha = 0.8f), center,
                    center + Offset(d.x * radius, d.y * radius), 2.dp.toPx(), StrokeCap.Round,
                )
            } else {
                val bearing = targetBearingDeg(target)
                val d = dirOf(bearing)
                val frac = radarFraction(estimateDistanceCm(target))
                val tip = center + Offset(d.x * radius * 0.80f, d.y * radius * 0.80f)
                val base = center + Offset(d.x * radius * 0.08f, d.y * radius * 0.08f)
                val perp = Offset(-d.y, d.x)
                val left = base + Offset(perp.x * radius * 0.24f, perp.y * radius * 0.24f)
                val right = base - Offset(perp.x * radius * 0.24f, perp.y * radius * 0.24f)
                drawLine(CasirColors.Lime, center, base, 6.dp.toPx(), StrokeCap.Round)
                val arrow = Path().apply {
                    moveTo(tip.x, tip.y); lineTo(left.x, left.y); lineTo(right.x, right.y); close()
                }
                drawPath(arrow, CasirColors.Lime)
                val dot = center + Offset(d.x * radius * frac, d.y * radius * frac)
                drawCircle(
                    color = CasirColors.Lime.copy(alpha = (1f - pulse) * 0.7f),
                    radius = 7.dp.toPx() + pulse * 9.dp.toPx(), center = dot,
                    style = Stroke(2.dp.toPx()),
                )
                drawCircle(Color.White, 5.dp.toPx(), dot)
                drawCircle(CasirColors.Lime, 5.dp.toPx(), dot, style = Stroke(2.dp.toPx()))
            }
            // You: centre dot.
            drawCircle(Color.White, 4.5.dp.toPx(), center)
            drawCircle(CasirColors.Lime, 7.dp.toPx(), center, style = Stroke(1.5.dp.toPx()))
            // Frame-direction labels.
            val paint = Paint().apply {
                isAntiAlias = true
                textSize = 9.sp.toPx()
                typeface = android.graphics.Typeface.DEFAULT_BOLD
                textAlign = Paint.Align.CENTER
                color = android.graphics.Color.argb(200, 234, 247, 236)
            }
            val c = drawContext.canvas.nativeCanvas
            c.drawText("İLERİ", center.x, center.y - radius - 3.dp.toPx(), paint)
            c.drawText("YAKIN", center.x, center.y + radius + 11.dp.toPx(), paint)
            c.drawText("SOL", center.x - radius - 12.dp.toPx(), center.y + 3.dp.toPx(), paint)
            c.drawText("SAĞ", center.x + radius + 12.dp.toPx(), center.y + 3.dp.toPx(), paint)
            c.drawText("SEN", center.x, center.y + 16.dp.toPx(), paint)
        }
        Text(
            text = target?.let { guidanceText(it) } ?: "Mantar aranıyor…",
            color = CasirColors.OnDark, fontSize = 11.sp, fontWeight = FontWeight.Bold,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            maxLines = 2,
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

private fun beepAndVibrate(context: Context) {
    try {
        val tones = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
        tones.startTone(ToneGenerator.TONE_PROP_ACK, 300)
    } catch (_: Exception) {
    }
    vibrate(context)
}

private fun vibrate(context: Context) {
    try {
        val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
        vibrator?.vibrate(VibrationEffect.createOneShot(150, VibrationEffect.DEFAULT_AMPLITUDE))
    } catch (_: Exception) {
    }
}

/**
 * El Dronu: the phone IS the drone. CameraX frames go to the Mac MLX YOLO
 * server over USB (adb reverse, 127.0.0.1:8765); boxes come back as overlay,
 * confirmed finds are logged with GPS-relative position + thumbnail.
 */
@Composable
fun HandheldDroneView() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var hasCam by remember { mutableStateOf(context.hasPerm(Manifest.permission.CAMERA)) }
    var hasLoc by remember { mutableStateOf(context.hasPerm(Manifest.permission.ACCESS_FINE_LOCATION)) }
    val camLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasCam = it }
    val locLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasLoc = it }
    LaunchedEffect(Unit) {
        if (!hasCam) camLauncher.launch(Manifest.permission.CAMERA)
        if (!hasLoc) locLauncher.launch(Manifest.permission.ACCESS_FINE_LOCATION)
    }

    var running by remember { mutableStateOf(true) }
    var serverHost by remember { mutableStateOf("127.0.0.1:8765") }
    var detections by remember { mutableStateOf<List<HandheldDetection>>(emptyList()) }
    var status by remember { mutableStateOf("Başlatılıyor…") }
    var inferenceMs by remember { mutableStateOf(0f) }
    var framesOk by remember { mutableIntStateOf(0) }
    val finds = remember { mutableStateListOf<HandheldFind>() }
    var nextFindId by remember { mutableIntStateOf(1) }
    var prevDetections by remember { mutableStateOf<List<HandheldDetection>>(emptyList()) }
    var lastFindAtMs by remember { mutableStateOf(0L) }
    var lastFindEast by remember { mutableStateOf<Double?>(null) }
    var lastFindNorth by remember { mutableStateOf<Double?>(null) }

    var currentFix by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var originFix by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    val relEast = remember(currentFix, originFix) {
        val f = currentFix
        val o = originFix
        if (f == null || o == null) null else (f.second - o.second) * 111_320.0 * cos(Math.toRadians(o.first))
    }
    val relNorth = remember(currentFix, originFix) {
        val f = currentFix
        val o = originFix
        if (f == null || o == null) null else (f.first - o.first) * 110_540.0
    }

    DisposableEffect(hasLoc) {
        var listener: LocationListener? = null
        if (hasLoc) {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
            val l = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    currentFix = location.latitude to location.longitude
                }

                override fun onProviderDisabled(provider: String) {}
                override fun onProviderEnabled(provider: String) {}
                @Deprecated("deprecated")
                override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            }
            listener = l
            try {
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1_000L, 1f, l)
            } catch (_: Exception) {
            }
            try {
                lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 1_000L, 1f, l)
            } catch (_: Exception) {
            }
            try {
                lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)?.let {
                    currentFix = it.latitude to it.longitude
                }
            } catch (_: Exception) {
            }
        }
        onDispose {
            listener?.let {
                (context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager)?.removeUpdates(it)
            }
        }
    }

    val analyzerRef = remember { AnalyzerRef() }
    val guide = remember { TtsGuide() }
    var voiceOn by remember { mutableStateOf(true) }
    DisposableEffect(Unit) {
        guide.tts = TextToSpeech(context) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val r = guide.tts?.setLanguage(Locale("tr", "TR"))
                guide.ready = r != null && r != TextToSpeech.LANG_MISSING_DATA && r != TextToSpeech.LANG_NOT_SUPPORTED
            }
        }
        onDispose {
            guide.ready = false
            try { guide.tts?.stop(); guide.tts?.shutdown() } catch (_: Exception) {}
            guide.tts = null
        }
    }
    // Defined before the analyzer so its (remembered) callback can call them;
    // all mute/throttle state lives in `guide`, not in Compose state.
    fun speak(text: String): Boolean {
        if (!guide.enabled || !guide.ready) return false
        return try {
            guide.tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "guide") != TextToSpeech.ERROR
        } catch (_: Exception) { false }
    }
    fun speakGuidance(best: HandheldDetection?) {
        val now = System.currentTimeMillis()
        if (best == null) {
            guide.lastText = ""
            if (now - guide.lastNoneMs >= 12_000) {
                guide.lastNoneMs = now
                speak("Mantar aranıyor. Telefonu yavaşça gezdir.")
            }
            return
        }
        val text = guidanceText(best)
        val changed = text != guide.lastText
        val stale = now - guide.lastMs >= 3_500
        if ((changed || stale) && now - guide.lastMs >= 1_600) {
            guide.lastText = text
            guide.lastMs = now
            speak(text)
        }
    }
    val currentServerHost by rememberUpdatedState(serverHost)
    val currentEast by rememberUpdatedState(relEast)
    val currentNorth by rememberUpdatedState(relNorth)
    val analyzer = remember {
        FrameAnalyzer { bmp640, jpeg, seq ->
            scope.launch(Dispatchers.IO) {
                try {
                    val result = postDetect("http://$currentServerHost/detect", jpeg)
                    framesOk += 1
                    inferenceMs = result.inferenceMs
                    val shown = result.detections.filter { it.score >= DISPLAY_SCORE }
                    detections = shown
                    status = "Server bağlı · kare $framesOk · ${result.inferenceMs.toInt()} ms"
                    // Confirm: strong mushroom in two consecutive frames, nearby centre.
                    val best = shown.filter { it.className == "mushroom" }.maxByOrNull { it.score }
                    val now = System.currentTimeMillis()
                    val east = currentEast
                    val north = currentNorth
                    val confirmed = best != null && best.score >= CONFIRM_SCORE && prevDetections.any { p ->
                        p.className == "mushroom" &&
                            hypot((p.x1 + p.x2) / 2 - (best.x1 + best.x2) / 2,
                                (p.y1 + p.y2) / 2 - (best.y1 + best.y2) / 2) < 120f
                    }
                    val sameSpot = east != null && north != null && lastFindEast != null &&
                        hypot(east - lastFindEast!!, north - lastFindNorth!!) < 1.0
                    if (confirmed && now - lastFindAtMs > 5_000 && !sameSpot) {
                        lastFindAtMs = now
                        lastFindEast = east
                        lastFindNorth = north
                        val find = HandheldFind(
                            id = nextFindId++,
                            east = east, north = north,
                            score = best.score,
                            label = best.species?.replace('_', ' ') ?: "çaşır mantarı",
                            thumb = cropThumb(bmp640, best),
                            atMs = now,
                        )
                        launch(Dispatchers.Main) { finds.add(0, find) }
                        guide.lastText = ""
                        guide.lastMs = now
                        if (speak("Mantar bulundu. ${guidanceText(best)}")) vibrate(context)
                        else beepAndVibrate(context)
                    } else {
                        speakGuidance(best)
                    }
                    prevDetections = shown
                } catch (e: Exception) {
                    detections = emptyList()
                    prevDetections = emptyList()
                    status = "Server hatası (${e.message ?: e.javaClass.simpleName}) — Mac server + adb reverse kontrol et"
                } finally {
                    analyzerRef.analyzer?.inFlight = false
                    bmp640.recycle()
                }
            }
        }.also { analyzerRef.analyzer = it }
    }

    val previewView = remember {
        PreviewView(context).apply { scaleType = PreviewView.ScaleType.FILL_CENTER }
    }
    val lifecycleOwner = context as? LifecycleOwner
    DisposableEffect(hasCam, running, lifecycleOwner) {
        analyzer.active = hasCam && running
        if (!hasCam || !running || lifecycleOwner == null) {
            onDispose { analyzer.active = false }
        } else {
            val providerFuture = ProcessCameraProvider.getInstance(context)
            providerFuture.addListener({
                val provider = providerFuture.get()
                val rotation = previewView.display?.rotation ?: Surface.ROTATION_0
                val preview = Preview.Builder()
                    .setTargetAspectRatio(AspectRatio.RATIO_4_3)
                    .setTargetRotation(rotation)
                    .build()
                    .also { it.setSurfaceProvider(previewView.surfaceProvider) }
                val analysis = ImageAnalysis.Builder()
                    .setTargetAspectRatio(AspectRatio.RATIO_4_3)
                    .setTargetRotation(rotation)
                    .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                    .also { it.setAnalyzer(handheldExecutor, analyzer) }
                try {
                    provider.unbindAll()
                    provider.bindToLifecycle(lifecycleOwner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                } catch (t: Throwable) {
                    status = "Kamera açılamadı: ${t.message}"
                }
            }, ContextCompat.getMainExecutor(context))
            onDispose {
                analyzer.active = false
                runCatching { providerFuture.get()?.unbindAll() }
            }
        }
    }

    // Best target mushroom, drives the radar arrow + caption.
    val target = detections.filter { it.className == "mushroom" }.maxByOrNull { it.score }

    Column(modifier = Modifier.fillMaxSize()) {
        // 4:3 preview; detection square is its centre crop (see overlay mapping).
        Box(
            modifier = Modifier.fillMaxWidth().aspectRatio(4f / 3f)
                .clip(RoundedCornerShape(22.dp))
                .background(Color.Black)
                .border(1.dp, CasirColors.Line, RoundedCornerShape(22.dp)),
        ) {
            if (hasCam) {
                AndroidView(factory = { previewView }, modifier = Modifier.fillMaxSize())
            } else {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                    modifier = Modifier.fillMaxSize().padding(24.dp),
                ) {
                    Text("Kamera izni gerekli", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                    Button(
                        onClick = { camLauncher.launch(Manifest.permission.CAMERA) },
                        modifier = Modifier.padding(top = 14.dp),
                    ) { Text("Kamera izni ver") }
                }
            }
            Canvas(modifier = Modifier.fillMaxSize()) {
                val side = size.height
                val offX = (size.width - side) / 2f
                val paint = Paint().apply {
                    isAntiAlias = true
                    textSize = 13.sp.toPx()
                    typeface = android.graphics.Typeface.DEFAULT_BOLD
                }
                // Only the target mushroom is drawn; non-target (yellow) boxes stay off-screen.
                for (det in detections.filter { it.className == "mushroom" }) {
                    val color = Color(0xFF9BE05A)
                    val left = offX + det.x1 / MODEL_PX * side
                    val top = det.y1 / MODEL_PX * side
                    val w = (det.x2 - det.x1) / MODEL_PX * side
                    val h = (det.y2 - det.y1) / MODEL_PX * side
                    drawRect(color, topLeft = Offset(left, top), size = Size(w, h), style = Stroke(2.5.dp.toPx()))
                    val label = (det.species?.replace('_', ' ') ?: det.className) +
                        " %${(det.score * 100).toInt()}"
                    paint.color = android.graphics.Color.WHITE
                    drawContext.canvas.nativeCanvas.drawText(
                        label, left + 4f, (top - 6f).coerceAtLeast(14f), paint,
                    )
                }
                // Drone-style centre reticle over the detection square.
                val cx = offX + side / 2
                val cy = side / 2
                val gap = 7.dp.toPx()
                val len = 20.dp.toPx()
                val reticle = Color.White.copy(alpha = 0.75f)
                drawLine(reticle, Offset(cx - gap - len, cy), Offset(cx - gap, cy), 2.dp.toPx(), StrokeCap.Round)
                drawLine(reticle, Offset(cx + gap, cy), Offset(cx + gap + len, cy), 2.dp.toPx(), StrokeCap.Round)
                drawLine(reticle, Offset(cx, cy - gap - len), Offset(cx, cy - gap), 2.dp.toPx(), StrokeCap.Round)
                drawLine(reticle, Offset(cx, cy + gap), Offset(cx, cy + gap + len), 2.dp.toPx(), StrokeCap.Round)
            }
            Text(
                text = status,
                color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                modifier = Modifier.align(Alignment.BottomStart)
                    .padding(10.dp).clip(RoundedCornerShape(50))
                    .background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 10.dp, vertical = 5.dp),
            )
            if (running && target == null) {
                Text(
                    text = "Mantar aranıyor… telefonu yavaşça gezdir",
                    color = Color.White, fontSize = 11.sp,
                    modifier = Modifier.align(Alignment.TopStart)
                        .padding(12.dp).clip(RoundedCornerShape(50))
                        .background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
            // Find-My style radar: you in the centre, arrow locked on the mushroom.
            Box(modifier = Modifier.align(Alignment.BottomEnd).padding(10.dp)) {
                FindRadar(target)
            }
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
        ) {
            Button(
                onClick = { running = !running },
                colors = ButtonDefaults.buttonColors(
                    containerColor = CasirColors.Lime, contentColor = CasirColors.DarkText,
                ),
                modifier = Modifier.weight(1f).heightIn(min = 48.dp),
            ) {
                Text(if (running) "Durdur" else "Aramayı Başlat", fontWeight = FontWeight.ExtraBold)
            }
            Button(
                onClick = { originFix = currentFix },
                enabled = currentFix != null,
                modifier = Modifier.weight(1f).heightIn(min = 48.dp),
            ) {
                Text("📍 Sıfırla (0,0)", fontWeight = FontWeight.Bold)
            }
            Button(
                onClick = {
                    voiceOn = !voiceOn
                    guide.enabled = voiceOn
                    if (!voiceOn) try { guide.tts?.stop() } catch (_: Exception) {}
                },
                colors = if (voiceOn) ButtonDefaults.buttonColors(
                    containerColor = CasirColors.Lime, contentColor = CasirColors.DarkText,
                ) else ButtonDefaults.buttonColors(
                    containerColor = CasirColors.Surface, contentColor = CasirColors.OnDark,
                ),
                modifier = Modifier.weight(1f).heightIn(min = 48.dp),
            ) {
                Text(if (voiceOn) "🔊 Ses Açık" else "🔇 Ses Kapalı", fontWeight = FontWeight.Bold)
            }
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
        ) {
            OutlinedTextField(
                value = serverHost,
                onValueChange = { serverHost = it },
                label = { Text("Server (USB: 127.0.0.1:8765)") },
                singleLine = true,
                modifier = Modifier.weight(1f),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedTextColor = CasirColors.OnDark, unfocusedTextColor = CasirColors.OnDark,
                    focusedContainerColor = CasirColors.Surface, unfocusedContainerColor = CasirColors.Surface,
                ),
            )
            Text(
                text = when {
                    relEast != null && relNorth != null ->
                        "X %.1f m\nZ %.1f m".format(Locale.US, relEast, relNorth)
                    currentFix != null -> "GPS var\nSıfırla'ya bas"
                    else -> "GPS yok"
                },
                color = CasirColors.OnDark, fontSize = 12.sp, fontWeight = FontWeight.Bold,
            )
        }

        Text(
            text = "Buluntular (${finds.size}) · ${inferenceMs.toInt()} ms/çıkarım",
            color = CasirColors.OnDark, fontSize = 13.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(top = 10.dp),
        )
        if (finds.isEmpty()) {
            Text(
                text = "Henüz buluntu yok. Mantar iki kare üst üste görünürse buraya düşer.",
                color = CasirColors.Muted, fontSize = 12.sp,
                modifier = Modifier.padding(top = 4.dp),
            )
        } else {
            LazyColumn(modifier = Modifier.fillMaxWidth().weight(1f).padding(top = 6.dp)) {
                items(finds, key = { it.id }) { find ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(vertical = 4.dp),
                    ) {
                        find.thumb?.let { thumb ->
                            Image(
                                bitmap = thumb.asImageBitmap(), contentDescription = "buluntu",
                                modifier = Modifier.size(48.dp).clip(RoundedCornerShape(10.dp)),
                            )
                        }
                        Column(modifier = Modifier.padding(start = 10.dp)) {
                            Text(
                                "${find.label} · %${(find.score * 100).toInt()}",
                                color = CasirColors.OnDark, fontSize = 14.sp, fontWeight = FontWeight.Bold,
                            )
                            Text(
                                if (find.east != null && find.north != null)
                                    "X %.1f m · Z %.1f m".format(Locale.US, find.east, find.north)
                                else "konum yok (GPS kilitlenmedi)",
                                color = CasirColors.Muted, fontSize = 12.sp,
                            )
                        }
                    }
                }
            }
        }
    }
}
