package tr.casir.companion.connection

import android.graphics.BitmapFactory
import android.media.AudioManager
import android.media.ToneGenerator
import android.util.Base64
import org.json.JSONObject
import tr.casir.companion.state.CompanionState
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException

/**
 * Reads the Godot MobileBridge protocol: 4-byte big-endian length + UTF-8 JSON.
 * Message types: terrain, frame, find, status, camera_source, ping.
 *
 * One worker thread owns the connection lifecycle: it auto-reconnects with
 * backoff while [desired] is true, so a dropped socket (Godot restart, Wi-Fi
 * hiccup) heals by itself and a stale thread can never overwrite fresh state.
 * A read timeout longer than the bridge heartbeat (3 s) means a dead peer.
 */
class TcpClient(private val state: CompanionState) {
    @Volatile private var socket: Socket? = null
    @Volatile private var outStream: DataOutputStream? = null
    @Volatile private var desired = false
    @Volatile private var host = ""
    @Volatile private var port = 4242
    @Volatile private var lastDroneAt = 0L
    @Volatile private var lastFrameAt = 0L
    @Volatile private var lastTerrainBytes = -1
    private var worker: Thread? = null
    private var toneGenerator: ToneGenerator? = null

    fun connect(host: String, port: Int) {
        this.host = host
        this.port = port
        desired = true
        state.status = "Bağlanılıyor: $host:$port"
        if (worker?.isAlive != true) {
            worker = Thread { runLoop() }.apply { isDaemon = true; start() }
        }
    }

    fun disconnect() {
        desired = false
        try { toneGenerator?.release() } catch (_: Exception) {}
        toneGenerator = null
        closeSocket()
        state.connected = false
        state.status = "Bağlı değil"
    }

    private fun closeSocket() {
        try { socket?.close() } catch (_: Exception) {}
        socket = null
        outStream = null
    }

    private fun runLoop() {
        var backoffMs = 1_000L
        while (desired) {
            var s: Socket? = null
            try {
                s = Socket()
                socket = s
                s.connect(InetSocketAddress(host, port), 5_000)
                s.soTimeout = 12_000
                outStream = DataOutputStream(s.getOutputStream())
                if (!desired) break
                state.connected = true
                state.status = "Bağlandı · $host:$port"
                // Sync the frame source with the bridge right away so images
                // flow on connect instead of waiting for a manual chip tap.
                selectCamera(state.cameraSource)
                val input = DataInputStream(s.getInputStream())
                var lastMessageAt = System.currentTimeMillis()
                var gotMessage = false
                while (desired && !s.isClosed) {
                    try {
                        val length = input.readInt()
                        if (length <= 0 || length > 64 * 1024 * 1024) {
                            throw IOException("Geçersiz mesaj boyu: $length")
                        }
                        val body = ByteArray(length)
                        input.readFully(body)
                        lastMessageAt = System.currentTimeMillis()
                        if (!gotMessage) {
                            gotMessage = true
                            backoffMs = 1_000L
                        }
                        handle(JSONObject(String(body, Charsets.UTF_8)))
                    } catch (e: SocketTimeoutException) {
                        // Bridge pings every 3 s; 14 s of silence = dead peer.
                        if (System.currentTimeMillis() - lastMessageAt > 14_000) {
                            throw IOException("Zaman aşımı (14 s mesaj yok)")
                        }
                    }
                }
            } catch (e: Exception) {
                if (desired) {
                    state.status = "Bağlantı koptu, yeniden deneniyor: ${e.message ?: e.javaClass.simpleName}"
                }
            } finally {
                try { s?.close() } catch (_: Exception) {}
                if (socket === s) {
                    socket = null
                    outStream = null
                }
                if (desired) state.connected = false
            }
            if (desired) {
                try { Thread.sleep(backoffMs) } catch (_: InterruptedException) {}
                backoffMs = minOf(backoffMs * 2, 8_000L)
            }
        }
        state.connected = false
    }

    /** Asks Godot to stream frames from "survey" (drone AI) or "main" (window view). */
    fun selectCamera(source: String) {
        state.cameraSource = source
        state.latestFrame = null
        val out = outStream ?: return
        // Socket writes must not run on the UI thread.
        Thread {
            try {
                val body = JSONObject().put("type", "select_camera").put("source", source)
                    .toString().toByteArray(Charsets.UTF_8)
                synchronized(out) {
                    out.writeInt(body.size)
                    out.write(body)
                    out.flush()
                }
            } catch (e: Exception) {
                state.status = "Kamera seçimi gönderilemedi: ${e.message ?: e.javaClass.simpleName}"
            }
        }.apply { isDaemon = true; start() }
    }

    /** Short rising beep when a new mushroom is found; failures (emulator, muted stream) stay silent. */
    private fun beepFind() {
        try {
            val tones = toneGenerator ?: ToneGenerator(AudioManager.STREAM_MUSIC, 100).also { toneGenerator = it }
            tones.startTone(ToneGenerator.TONE_PROP_ACK, 300)
        } catch (_: Exception) {
        }
    }

    private fun handle(msg: JSONObject) {
        // Throttle pose writes to 4 Hz so the map canvas doesn't redraw per frame.
        msg.optJSONObject("drone")?.let { drone ->
            val now = System.currentTimeMillis()
            if (!state.hasDrone || now - lastDroneAt >= 250) {
                lastDroneAt = now
                state.droneX = drone.optDouble("x")
                state.droneZ = drone.optDouble("z")
                state.droneYaw = drone.optDouble("yaw").toFloat()
                state.hasDrone = true
            }
        }
        when (msg.optString("type")) {
            "ping" -> Unit // heartbeat only; liveness tracked via lastMessageAt
            "terrain" -> {
                val png = Base64.decode(msg.optString("png_b64"), Base64.DEFAULT)
                // Same-size terrain replay: skip the decode (flood guard).
                if (png.size == lastTerrainBytes && state.terrainBitmap != null) return
                lastTerrainBytes = png.size
                val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
                if (bitmap != null) {
                    state.originX = msg.optDouble("origin_x")
                    state.originY = msg.optDouble("origin_y")
                    state.widthM = msg.optDouble("width_m")
                    state.depthM = msg.optDouble("depth_m")
                    state.terrainBitmap = bitmap
                }
            }
            "frame" -> {
                // Cap decode+upload at ~5 fps; excess frames are dropped unread.
                val now = System.currentTimeMillis()
                if (now - lastFrameAt < 200) return
                lastFrameAt = now
                val jpeg = Base64.decode(msg.optString("jpeg_b64"), Base64.DEFAULT)
                val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
                if (bitmap != null) {
                    state.latestFrame = bitmap
                    state.frameSeq = msg.optInt("seq")
                    // Deliberately NOT adopting msg.source as the selection:
                    // the bridge label flips to "main" for its idle fallback,
                    // and echoing that back on reconnect used to lock the
                    // survey feed out for good. The chip is the user's choice.
                }
            }
            "find_image" -> {
                val jpeg = Base64.decode(msg.optString("jpeg_b64"), Base64.DEFAULT)
                val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
                if (bitmap != null) {
                    state.applyCloseup(msg.optDouble("x"), msg.optDouble("z"), bitmap)
                }
            }
            "find" -> {
                val isNew = state.applyFind(
                    x = msg.optDouble("x"), y = msg.optDouble("y"), z = msg.optDouble("z"),
                    confidence = msg.optDouble("confidence"),
                    zone = msg.optInt("zone", -1),
                    observations = msg.optInt("observations", 1),
                )
                // Audible alert only for a genuinely new mushroom; reconnect
                // replays of old finds (applyFind == false) stay silent.
                if (isNew) beepFind()
            }
            "camera_source" -> state.cameraSource = msg.optString("source", state.cameraSource)
            "status" -> {
                if (msg.has("camera_source")) {
                    state.cameraSource = msg.optString("camera_source", state.cameraSource)
                }
                state.status = msg.optString("message", state.status)
            }
        }
    }
}
