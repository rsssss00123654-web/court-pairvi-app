#!/usr/bin/env python3
"""Configure the reviewed native bridges in Flutter's generated Android host."""

from pathlib import Path
import re
import sys

if len(sys.argv) != 2:
    raise SystemExit("Usage: configure_vault_crypto.py <MainActivity.kt>")

activity_path = Path(sys.argv[1])
source = activity_path.read_text(encoding="utf-8")
package_match = re.search(r"^package\s+([A-Za-z0-9_.]+)", source, re.MULTILINE)
if package_match is None:
    raise SystemExit("Could not determine generated Android package name")
package_name = package_match.group(1)

import_line = "import io.flutter.embedding.engine.FlutterEngine"
if import_line not in source:
    source = source.replace(
        "import io.flutter.embedding.android.FlutterFragmentActivity",
        "import io.flutter.embedding.android.FlutterFragmentActivity\n" + import_line,
        1,
    )

activity_class = re.compile(r"class\s+MainActivity\s*:\s*FlutterFragmentActivity\s*\(\s*\)")
replacement = """class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DocumentVaultChannel.register(this, flutterEngine)
        HealthCheckChannel.register(this, flutterEngine)
        AppUpdateInstallerChannel.register(this, flutterEngine)
        PairviVoiceChannel.register(this, flutterEngine)
        PairviLocalOcrChannel.register(this, flutterEngine)
        io.flutter.plugin.common.MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.pairvi.register/app_security").setMethodCallHandler { call, result ->
            if (call.method == "setSecure" && call.arguments is Boolean) {
                val flag = android.view.WindowManager.LayoutParams.FLAG_SECURE
                if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                result.success(null)
            } else result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        PairviVoiceChannel.onPermissionResult(this, requestCode, grantResults)
    }

    override fun onStop() {
        PairviVoiceChannel.cancel(this)
        super.onStop()
    }

    override fun onDestroy() {
        PairviVoiceChannel.cancel(this)
        super.onDestroy()
    }
}"""
activity_match = activity_class.search(source)
if activity_match is None:
    raise SystemExit("Could not attach DocumentVaultChannel to generated MainActivity")
# This script owns the generated host, but must not append a second class body
# on a repeated setup or silently discard a developer's custom native code.
existing_body = source[activity_match.end():].strip()
generated_body = replacement[replacement.index("{"):].strip()
if (existing_body and existing_body != generated_body
        and re.fullmatch(r"\{\s*\}", existing_body) is None):
    raise SystemExit("MainActivity has an unexpected body; preserve and review its native changes")
source = source[:activity_match.start()] + replacement + "\n"
activity_path.write_text(source, encoding="utf-8")

channel_source = r'''package __PACKAGE__

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.google.crypto.tink.InsecureSecretKeyAccess
import com.google.crypto.tink.KeysetHandle
import com.google.crypto.tink.KeyTemplates
import com.google.crypto.tink.StreamingAead
import com.google.crypto.tink.TinkJsonProtoKeysetFormat
import com.google.crypto.tink.streamingaead.StreamingAeadConfig
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.channels.ReadableByteChannel
import java.nio.channels.WritableByteChannel
import java.nio.charset.StandardCharsets.UTF_8
import java.util.concurrent.Executors

internal object DocumentVaultChannel {
    private const val CHANNEL = "com.pairvi.register/document_vault"
    private const val KEY_TEMPLATE = "AES128_GCM_HKDF_1MB"
    private const val AAD_PREFIX = "court-pairvi:document-vault:v1:"
    private const val BUFFER_SIZE = 1024 * 1024
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(activity: FlutterFragmentActivity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                when (call.method) {
                    "createKeyset" -> runWorker(result) { createKeyset() }
                    "validateKeyset" -> runWorker(result) {
                        validateKeyset(args)
                        null
                    }
                    "encryptFile" -> runWorker(result) {
                        transform(activity, args, encrypt = true)
                        null
                    }
                    "decryptFile" -> runWorker(result) {
                        transform(activity, args, encrypt = false)
                        null
                    }
                    "verifyFile" -> runWorker(result) {
                        verifyFile(activity, args)
                        null
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun runWorker(result: MethodChannel.Result, operation: () -> Any?) {
        worker.execute {
            try {
                val value = operation()
                mainHandler.post { result.success(value) }
            } catch (_: Exception) {
                mainHandler.post {
                    result.error(
                        "DOCUMENT_VAULT_FAILURE",
                        "Encrypted document operation failed.",
                        null
                    )
                }
            }
        }
    }

    private fun createKeyset(): String {
        requireStreamingAead()
        val handle = KeysetHandle.generateNew(KeyTemplates.get(KEY_TEMPLATE))
        return TinkJsonProtoKeysetFormat.serializeKeyset(
            handle,
            InsecureSecretKeyAccess.get()
        )
    }

    private fun validateKeyset(args: Map<*, *>) {
        requireStreamingAead()
        val keyset = args["keyset"] as? String ?: error("Missing keyset")
        val handle = TinkJsonProtoKeysetFormat.parseKeyset(
            keyset,
            InsecureSecretKeyAccess.get()
        )
        // Parsing alone is insufficient: disabled/missing key material or an
        // incompatible key type must fail before startup removes staged data.
        handle.getPrimitive(StreamingAead::class.java)
    }

    private fun verifyFile(context: Context, args: Map<*, *>) {
        requireStreamingAead()
        val keyset = args["keyset"] as? String ?: error("Missing keyset")
        val sourcePath = args["sourcePath"] as? String ?: error("Missing source path")
        val associatedData = args["associatedData"] as? String ?: error("Missing associated data")
        require(associatedData.startsWith(AAD_PREFIX) && associatedData.length <= 128)

        val source = File(sourcePath).canonicalFile
        val vaultRoot = File(context.filesDir, "court_pairvi_vault").canonicalFile
        require(source.isFile)
        require(source.parentFile == vaultRoot)
        require(Regex("^v_[a-f0-9]{32}\\.cpv$").matches(source.name))
        require(isInside(context.filesDir, source))

        val handle = TinkJsonProtoKeysetFormat.parseKeyset(
            keyset,
            InsecureSecretKeyAccess.get()
        )
        val streamingAead = handle.getPrimitive(StreamingAead::class.java)

        // Read all authenticated plaintext segments into a bounded direct
        // buffer, discarding each segment in memory. No cache file or second
        // plaintext copy is created. Reading to EOF authenticates the final
        // segment and detects truncation as well as tampering.
        FileInputStream(source).channel.use { input ->
            val decrypted: ReadableByteChannel = streamingAead.newDecryptingChannel(
                input,
                associatedData.toByteArray(UTF_8)
            )
            decrypted.use { clear -> drain(clear) }
        }
    }

    private fun drain(input: ReadableByteChannel) {
        val buffer = ByteBuffer.allocateDirect(BUFFER_SIZE)
        while (true) {
            buffer.clear()
            val read = input.read(buffer)
            if (read < 0) break
            if (read == 0) {
                Thread.yield()
            } else {
                // The decrypted bytes are deliberately discarded.
                buffer.clear()
            }
        }
    }

    private fun transform(context: Context, args: Map<*, *>, encrypt: Boolean) {
        requireStreamingAead()
        val keyset = args["keyset"] as? String ?: error("Missing keyset")
        val sourcePath = args["sourcePath"] as? String ?: error("Missing source path")
        val destinationPath = args["destinationPath"] as? String ?: error("Missing destination path")
        val associatedData = args["associatedData"] as? String ?: error("Missing associated data")
        require(associatedData.startsWith(AAD_PREFIX) && associatedData.length <= 128)

        val handle = TinkJsonProtoKeysetFormat.parseKeyset(
            keyset,
            InsecureSecretKeyAccess.get()
        )
        val streamingAead = handle.getPrimitive(StreamingAead::class.java)
        val source = File(sourcePath).canonicalFile
        val destination = File(destinationPath).canonicalFile
        require(source.isFile)
        require(destination.parentFile != null)

        if (encrypt) {
            require(isInside(context.filesDir, destination))
        } else {
            require(isInside(context.filesDir, source))
            require(isInside(context.cacheDir, destination))
        }

        val parent = destination.parentFile!!
        if (!parent.exists() && !parent.mkdirs()) {
            throw IllegalStateException("Could not create private vault directory")
        }
        if (destination.exists() && !destination.delete()) {
            throw IllegalStateException("Could not replace staging output")
        }

        try {
            if (encrypt) {
                FileInputStream(source).channel.use { input ->
                    FileOutputStream(destination).channel.use { output ->
                        val encrypted: WritableByteChannel =
                            streamingAead.newEncryptingChannel(
                                output,
                                associatedData.toByteArray(UTF_8)
                            )
                        encrypted.use { sink -> copy(input, sink) }
                    }
                }
            } else {
                FileInputStream(source).channel.use { input ->
                    FileOutputStream(destination).channel.use { output ->
                        val decrypted: ReadableByteChannel =
                            streamingAead.newDecryptingChannel(
                                input,
                                associatedData.toByteArray(UTF_8)
                            )
                        decrypted.use { clear -> copy(clear, output) }
                    }
                }
            }
        } catch (failure: Exception) {
            destination.delete()
            throw failure
        }

        if (!destination.isFile || destination.length() == 0L) {
            destination.delete()
            throw IllegalStateException("Encrypted document output is empty")
        }
    }

    private fun copy(input: ReadableByteChannel, output: WritableByteChannel) {
        val buffer = ByteBuffer.allocateDirect(BUFFER_SIZE)
        while (true) {
            buffer.clear()
            val read = input.read(buffer)
            if (read < 0) break
            if (read == 0) continue
            buffer.flip()
            while (buffer.hasRemaining()) {
                if (output.write(buffer) == 0) Thread.yield()
            }
        }
    }

    private fun isInside(parent: File, child: File): Boolean =
        child.canonicalPath.startsWith(parent.canonicalPath + File.separator)

    private fun requireStreamingAead() {
        if (Build.VERSION.SDK_INT < 23) {
            throw IllegalStateException("Encrypted document vault requires Android 6.0 or newer")
        }
        StreamingAeadConfig.register()
    }
}
'''
channel_source = channel_source.replace("__PACKAGE__", package_name)
(activity_path.parent / "DocumentVaultChannel.kt").write_text(channel_source, encoding="utf-8")
print("Configured Tink Streaming AEAD host bridge.")


health_channel_source = r'''package __PACKAGE__

import android.os.Handler
import android.os.Looper
import android.os.StatFs
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal object HealthCheckChannel {
    private const val CHANNEL = "com.pairvi.register/health"
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(activity: FlutterFragmentActivity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "availableStorageBytes" -> worker.execute {
                        try {
                            // filesDir and the encrypted database share the
                            // app-private Android data filesystem.
                            val bytes = StatFs(activity.filesDir.absolutePath).availableBytes
                            mainHandler.post { result.success(bytes) }
                        } catch (_: Exception) {
                            mainHandler.post {
                                result.error(
                                    "HEALTH_STORAGE_UNAVAILABLE",
                                    "Available device storage could not be read.",
                                    null
                                )
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
'''
health_channel_source = health_channel_source.replace("__PACKAGE__", package_name)
(activity_path.parent / "HealthCheckChannel.kt").write_text(
    health_channel_source, encoding="utf-8"
)


app_update_channel_source = r'''package __PACKAGE__

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal object AppUpdateInstallerChannel {
    private const val CHANNEL = "com.pairvi.register/app_update_installer"
    private const val APK_MIME = "application/vnd.android.package-archive"
    private const val MAX_APK_BYTES = 150L * 1024L * 1024L

    fun register(activity: FlutterFragmentActivity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestPackageInstalls" -> {
                        val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            activity.packageManager.canRequestPackageInstalls()
                        result.success(allowed)
                    }
                    "openInstallPermissionSettings" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:${activity.packageName}")
                                )
                                activity.startActivity(intent)
                            }
                            result.success(null)
                        } catch (error: Exception) {
                            result.error(
                                "UPDATE_PERMISSION_SETTINGS_FAILED",
                                "Could not open Android install permission settings.",
                                null
                            )
                        }
                    }
                    "installApk" -> {
                        try {
                            val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                            val suppliedPath = args["path"] as? String
                                ?: error("Missing APK path")
                            val apk = File(suppliedPath).canonicalFile
                            val cacheRoot = activity.cacheDir.canonicalFile
                            require(apk.isFile && apk.parentFile == cacheRoot)
                            require(apk.name.endsWith(".apk", ignoreCase = true))
                            require(apk.length() in 1L..MAX_APK_BYTES)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                !activity.packageManager.canRequestPackageInstalls()
                            ) {
                                error("Allow this app to install unknown apps in Android settings.")
                            }

                            val uri = FileProvider.getUriForFile(
                                activity,
                                "${activity.packageName}.updatefileprovider",
                                apk
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, APK_MIME)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            activity.startActivity(intent)
                            result.success(null)
                        } catch (error: Exception) {
                            result.error(
                                "UPDATE_INSTALLER_FAILED",
                                error.message ?: "Android package installer could not be opened.",
                                null
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
'''
app_update_channel_source = app_update_channel_source.replace("__PACKAGE__", package_name)
(activity_path.parent / "AppUpdateInstallerChannel.kt").write_text(
    app_update_channel_source, encoding="utf-8"
)
print("Configured Android verified APK installer bridge.")


# Generate a bounded, on-device voice channel. No network speech fallback.
voice_source = r'''package __PACKAGE__

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

object PairviVoiceChannel {
    private const val CHANNEL = "court_pairvi/voice"
    private const val PERMISSION = 4192
    private val handler = Handler(Looper.getMainLooper())
    private var owner: FlutterFragmentActivity? = null
    private var pending: MethodChannel.Result? = null
    private var speech: SpeechRecognizer? = null
    private var language = "hi-IN"
    private var generation = 0
    private var deadline: Runnable? = null

    fun register(activity: FlutterFragmentActivity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> {
                    val lang = call.argument<String>("language")
                    if (lang != "hi-IN" && lang != "en-IN") {
                        result.error("LANGUAGE", "Unsupported language", null)
                    } else if (pending != null) {
                        result.error("BUSY", "Speech session already active", null)
                    } else if (Build.VERSION.SDK_INT < 31 ||
                        !SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
                        result.error("UNAVAILABLE", "Local speech recognition unavailable", null)
                    } else {
                        owner = activity
                        pending = result
                        language = lang
                        val token = ++generation
                        deadline = Runnable { if (generation == token) finish(null, "TIMEOUT") }
                            .also { handler.postDelayed(it, 45000L) }
                        try {
                            if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION)
                            } else start(activity)
                        } catch (_: Exception) { finish(null, "VOICE_ERROR") }
                    }
                }
                "cancel" -> { cancel(activity); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    fun onPermissionResult(activity: FlutterFragmentActivity, code: Int, grants: IntArray) {
        if (code != PERMISSION || owner !== activity || pending == null) return
        if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) start(activity)
        else finish(null, "PERMISSION_DENIED")
    }

    private fun start(activity: FlutterFragmentActivity) {
        if (owner !== activity || pending == null || speech != null) return
        if (Build.VERSION.SDK_INT < 31) { finish(null, "UNAVAILABLE"); return }
        val token = generation
        try {
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            speech = recognizer
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onError(error: Int) {
                    if (generation == token) finish(null, "RECOGNITION_ERROR")
                }
                override fun onResults(results: Bundle?) {
                    if (generation != token) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim()
                    if (text.isNullOrBlank() || text.length > 12000) finish(null, "NO_RESULT")
                    else finish(text, null)
                }
            })
            recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1))
        } catch (_: Exception) { finish(null, "VOICE_ERROR") }
    }

    fun cancel(activity: FlutterFragmentActivity) {
        if (owner === activity) finish(null, null)
    }

    private fun finish(text: String?, error: String?) {
        val result = pending ?: return
        pending = null
        owner = null
        generation++
        deadline?.let { handler.removeCallbacks(it) }
        deadline = null
        val recognizer = speech
        speech = null
        try { recognizer?.cancel() } catch (_: Exception) {}
        try { recognizer?.destroy() } catch (_: Exception) {}
        if (error == null) result.success(text)
        else result.error(error, "Local voice recognition did not complete", null)
    }
}
'''
(activity_path.parent / "PairviVoiceChannel.kt").write_text(
    voice_source.replace("__PACKAGE__", package_name), encoding="utf-8"
)

# Reuse the generated native host; no new Flutter plugin or runtime permissions.
local_ocr_source = (Path(__file__).resolve().parent / "local_ocr_channel.kt").read_text(encoding="utf-8")
(activity_path.parent / "PairviLocalOcrChannel.kt").write_text(
    local_ocr_source.replace("__PACKAGE__", package_name), encoding="utf-8"
)
