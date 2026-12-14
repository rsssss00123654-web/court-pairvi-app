package __PACKAGE__

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The bundled Devanagari/Latin model is included at build time.
 * No Play services module-install requests, document uploads or document logs.
 * The explicit self-test uses a generated, non-personal synthetic bitmap.
 */
object PairviLocalOcrChannel {
    private const val CHANNEL = "com.pairvi.register/local_ocr"
    private const val MAX_BYTES = 20 * 1024 * 1024
    private const val MAX_SIDE = 3200
    private const val MAX_TEXT = 100000
    private const val MAX_BOXES = 16000
    private val busy = AtomicBoolean(false)
    private val executor = Executors.newSingleThreadExecutor()

    @Suppress("UNUSED_PARAMETER")
    fun register(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method !in setOf("status", "selfTest", "recognize")) {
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
                result.error("UNAVAILABLE", "Bundled OCR initialization failed", null)
                return@setMethodCallHandler
            } catch (_: LinkageError) {
                busy.set(false)
                result.error("UNAVAILABLE", "Bundled OCR initialization failed", null)
                return@setMethodCallHandler
            } catch (_: OutOfMemoryError) {
                busy.set(false)
                result.error("LOW_MEMORY", "Insufficient memory for OCR", null)
                return@setMethodCallHandler
            }
            val finished = AtomicBoolean(false)
            fun finish(value: Any? = null, error: String? = null, bitmap: Bitmap? = null) {
                if (!finished.compareAndSet(false, true)) return
                runCatching { recognizer.close() }
                runCatching { bitmap?.recycle() }
                busy.set(false)
                if (error == null) result.success(value)
                else result.error(error, "Local OCR could not complete", null)
            }
            // Status means the bundled client can be created; only selfTest
            // runs real inference and checks the synthetic result in Dart.
            when (call.method) {
                "status" -> finish(true)
                "selfTest" -> selfTest(recognizer, ::finish)
                "recognize" -> process(bytes!!, recognizer, ::finish)
            }
        }
    }

    private fun selfTest(
        recognizer: TextRecognizer,
        finish: (Any?, String?, Bitmap?) -> Unit
    ) {
        executor.execute {
            var bitmap: Bitmap? = null
            try {
                val sample = Bitmap.createBitmap(1100, 270, Bitmap.Config.ARGB_8888)
                bitmap = sample
                val canvas = Canvas(sample)
                canvas.drawColor(Color.WHITE)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.BLACK
                    textSize = 60f
                    typeface = Typeface.DEFAULT
                }
                canvas.drawText("अपराध संख्या 125/2026", 40f, 96f, paint)
                canvas.drawText("CJM-18", 40f, 204f, paint)
                recognizeBitmap(sample, recognizer, finish)
            } catch (_: Exception) {
                finish(null, "SELF_TEST_FAILED", bitmap)
            } catch (_: LinkageError) {
                finish(null, "UNAVAILABLE", bitmap)
            } catch (_: OutOfMemoryError) {
                finish(null, "LOW_MEMORY", bitmap)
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
                recognizeBitmap(image, recognizer, finish)
            } catch (_: Exception) {
                finish(null, "RECOGNITION_FAILED", bitmap)
            } catch (_: LinkageError) {
                finish(null, "UNAVAILABLE", bitmap)
            } catch (_: OutOfMemoryError) {
                finish(null, "LOW_MEMORY", bitmap)
            }
        }
    }

    private fun recognizeBitmap(
        image: Bitmap,
        recognizer: TextRecognizer,
        finish: (Any?, String?, Bitmap?) -> Unit
    ) {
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
                        // Preserve the existing bounded word geometry for table OCR.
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
                } catch (_: OutOfMemoryError) {
                    finish(null, "LOW_MEMORY", image)
                }
            }
            .addOnFailureListener { finish(null, "RECOGNITION_FAILED", image) }
            .addOnCanceledListener { finish(null, "RECOGNITION_FAILED", image) }
    }
}
