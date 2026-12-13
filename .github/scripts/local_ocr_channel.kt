package __PACKAGE__

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The only document operation is on-device recognition of bounded image bytes.
 * Model availability/download is separate and never receives a document.
 * No files, API keys, network vision calls, analytics events, or document logs.
 */
object PairviLocalOcrChannel {
    private const val CHANNEL = "com.pairvi.register/local_ocr"
    private const val MAX_BYTES = 20 * 1024 * 1024
    private const val MAX_SIDE = 3200
    private const val MAX_TEXT = 100000
    private const val MAX_BOXES = 16000
    private val busy = AtomicBoolean(false)
    private val executor = Executors.newSingleThreadExecutor()

    fun register(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method !in setOf("status", "download", "recognize")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = if (call.method == "recognize") call.argument<ByteArray>("bytes") else null
            if (call.method == "recognize" && (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES)) {
                result.error("INVALID_IMAGE", "Invalid image size", null)
                return@setMethodCallHandler
            }
            if (!busy.compareAndSet(false, true)) {
                result.error("BUSY", "Local OCR is already active", null)
                return@setMethodCallHandler
            }
            val recognizer = try {
                TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build())
            } catch (_: Exception) {
                busy.set(false)
                result.error("UNAVAILABLE", "Local OCR unavailable", null)
                return@setMethodCallHandler
            }
            fun finish(value: Any? = null, error: String? = null, bitmap: Bitmap? = null) {
                runCatching { recognizer.close() }
                runCatching { bitmap?.recycle() }
                busy.set(false)
                if (error == null) result.success(value)
                else result.error(error, "Local OCR could not complete", null)
            }
            try {
                val client = ModuleInstall.getClient(app)
                if (call.method == "download") {
                    // This method is invoked only by the model setup button.
                    // A successful request does not establish installation.
                    val request = ModuleInstallRequest.newBuilder().addApi(recognizer).build()
                    client.installModules(request)
                        .addOnSuccessListener { finish(it.areModulesAlreadyInstalled()) }
                        .addOnFailureListener { finish(error = "DOWNLOAD_FAILED") }
                        .addOnCanceledListener { finish(error = "DOWNLOAD_FAILED") }
                } else {
                    client.areModulesAvailable(recognizer)
                        .addOnSuccessListener { availability ->
                            if (call.method == "status") {
                                finish(availability.areModulesAvailable())
                            } else if (!availability.areModulesAvailable()) {
                                finish(error = "MODEL_NOT_READY")
                            } else {
                                // Never process an image until the model is installed.
                                process(bytes!!, recognizer, ::finish)
                            }
                        }
                        .addOnFailureListener { finish(error = "UNAVAILABLE") }
                        .addOnCanceledListener { finish(error = "UNAVAILABLE") }
                }
            } catch (_: Exception) {
                finish(error = "UNAVAILABLE")
            }
        }
    }

    private fun process(
        bytes: ByteArray,
        recognizer: TextRecognizer,
        finish: (Any?, String?, Bitmap?) -> Unit
    ) {
        executor.execute {
            var bitmap: Bitmap? = null
            try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                if (bounds.outWidth !in 1..MAX_SIDE || bounds.outHeight !in 1..MAX_SIDE) {
                    finish(null, "INVALID_IMAGE", null)
                    return@execute
                }
                val image = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (image == null) {
                    finish(null, "INVALID_IMAGE", null)
                    return@execute
                }
                bitmap = image
                recognizer.process(InputImage.fromBitmap(image, 0))
                    .addOnSuccessListener { recognized ->
                        try {
                            if (recognized.text.length > MAX_TEXT) {
                                finish(null, "TEXT_LIMIT", image)
                            } else {
                                val boxes = mutableListOf<Map<String, Any>>()
                                fun addBox(text: String, rect: android.graphics.Rect?) {
                                    if (rect == null || text.isBlank()) return
                                    if (boxes.size >= MAX_BOXES) throw IllegalArgumentException("Text limit")
                                    val left = rect.left.coerceIn(0, image.width)
                                    val top = rect.top.coerceIn(0, image.height)
                                    val right = rect.right.coerceIn(0, image.width)
                                    val bottom = rect.bottom.coerceIn(0, image.height)
                                    if (right <= left || bottom <= top) return
                                    boxes.add(mapOf("text" to text, "left" to left,
                                        "top" to top, "right" to right, "bottom" to bottom))
                                }
                                // Word boxes preserve column boundaries for the existing layout engine.
                                for (block in recognized.textBlocks) {
                                    for (line in block.lines) {
                                        if (line.elements.isEmpty()) addBox(line.text, line.boundingBox)
                                        else for (element in line.elements) addBox(element.text, element.boundingBox)
                                    }
                                }
                                finish(mapOf("text" to recognized.text, "width" to image.width,
                                    "height" to image.height, "boxes" to boxes), null, image)
                            }
                        } catch (_: Exception) {
                            finish(null, "TEXT_LIMIT", image)
                        }
                    }
                    .addOnFailureListener { finish(null, "RECOGNITION_FAILED", image) }
                    .addOnCanceledListener { finish(null, "RECOGNITION_FAILED", image) }
            } catch (_: Exception) {
                finish(null, "RECOGNITION_FAILED", bitmap)
            } catch (_: OutOfMemoryError) {
                finish(null, "INVALID_IMAGE", bitmap)
            }
        }
    }
}
