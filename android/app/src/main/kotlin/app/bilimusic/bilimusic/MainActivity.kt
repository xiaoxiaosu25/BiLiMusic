package app.bilimusic.bilimusic

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : AudioServiceActivity() {
    private data class PendingGallerySave(
        val bytes: ByteArray,
        val fileName: String,
        val mimeType: String,
        val result: MethodChannel.Result,
    )

    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var pendingGallerySave: PendingGallerySave? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "bilimusic/android_platform",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "request_notification_permission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.POST_NOTIFICATIONS,
                        ) == PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            result.success(true)
                        } else if (pendingNotificationPermissionResult != null) {
                            result.error(
                                "permission_in_progress",
                                "Notification permission request already in progress",
                                null,
                            )
                        } else {
                            pendingNotificationPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                NOTIFICATION_PERMISSION_REQUEST_CODE,
                            )
                        }
                    } else {
                        result.success(true)
                    }
                }
                "save_image_to_gallery" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val rawName = call.argument<String>("fileName")
                        ?: "bilimusic-qr-${System.currentTimeMillis()}.png"
                    val mimeType = call.argument<String>("mimeType") ?: "image/png"
                    val safeName = rawName
                        .replace(Regex("[\\\\/:*?\"<>|]"), "_")
                        .trim()
                        .ifEmpty { "bilimusic-qr-${System.currentTimeMillis()}.png" }
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("invalid_args", "Image bytes must not be empty", null)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        writeImageToGalleryAsync(bytes, safeName, mimeType, result)
                    } else {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.WRITE_EXTERNAL_STORAGE,
                        ) == PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            writeImageToGalleryAsync(bytes, safeName, mimeType, result)
                        } else if (pendingGallerySave != null) {
                            result.error(
                                "save_in_progress",
                                "Gallery save permission request already in progress",
                                null,
                            )
                        } else {
                            pendingGallerySave = PendingGallerySave(
                                bytes = bytes,
                                fileName = safeName,
                                mimeType = mimeType,
                                result = result,
                            )
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                STORAGE_PERMISSION_REQUEST_CODE,
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun writeImageToGalleryAsync(
        bytes: ByteArray,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        val appContext = applicationContext
        Thread {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val resolver = appContext.contentResolver
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                        put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                        put(
                            MediaStore.Images.Media.RELATIVE_PATH,
                            "${Environment.DIRECTORY_PICTURES}/BiLiMusic",
                        )
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = resolver.insert(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        values,
                    ) ?: throw IOException("Unable to create MediaStore entry")
                    try {
                        val stream = resolver.openOutputStream(uri)
                            ?: throw IOException("Unable to open MediaStore output stream")
                        stream.use { it.write(bytes) }
                        val publish = ContentValues().apply {
                            put(MediaStore.Images.Media.IS_PENDING, 0)
                        }
                        resolver.update(uri, publish, null, null)
                    } catch (failure: Exception) {
                        resolver.delete(uri, null, null)
                        throw failure
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val pictures = Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_PICTURES,
                    )
                    val targetDir = File(pictures, "BiLiMusic")
                    if (!targetDir.exists() && !targetDir.mkdirs()) {
                        throw IOException("Unable to create BiLiMusic pictures directory")
                    }
                    val targetFile = File(targetDir, fileName)
                    targetFile.writeBytes(bytes)
                    MediaScannerConnection.scanFile(
                        appContext,
                        arrayOf(targetFile.absolutePath),
                        arrayOf(mimeType),
                        null,
                    )
                }
                runOnUiThread { result.success(true) }
            } catch (failure: Exception) {
                runOnUiThread {
                    result.error(
                        "save_failed",
                        failure.message ?: "Failed to save image to gallery",
                        null,
                    )
                }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            NOTIFICATION_PERMISSION_REQUEST_CODE -> {
                val pending = pendingNotificationPermissionResult
                pendingNotificationPermissionResult = null
                if (pending != null) {
                    val granted = grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED
                    pending.success(granted)
                }
            }
            STORAGE_PERMISSION_REQUEST_CODE -> {
                val pending = pendingGallerySave
                pendingGallerySave = null
                if (pending != null) {
                    val granted = grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        writeImageToGalleryAsync(
                            pending.bytes,
                            pending.fileName,
                            pending.mimeType,
                            pending.result,
                        )
                    } else {
                        pending.result.error(
                            "permission_denied",
                            "Storage permission denied",
                            null,
                        )
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = null
        pendingGallerySave?.result?.error(
            "cancelled",
            "Activity destroyed before gallery save completed",
            null,
        )
        pendingGallerySave = null
        super.onDestroy()
    }

    private companion object {
        const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1001
        const val STORAGE_PERMISSION_REQUEST_CODE = 1002
    }
}
