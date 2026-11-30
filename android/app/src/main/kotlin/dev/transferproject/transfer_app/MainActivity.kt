package dev.transferproject.transfer_app

import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "uqzela/keepalive"
    private val shareChannelName = "uqzela/share"
    private var shareChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val intent = Intent(this, UqzelaKeepAliveService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, UqzelaKeepAliveService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedFile" -> result.success(copySharedFileToCache(intent))
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        copySharedFileToCache(intent)?.let { path ->
            shareChannel?.invokeMethod("sharedFile", path)
        }
    }

    private fun copySharedFileToCache(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return null

        return try {
            val displayName = queryDisplayName(uri)
            val suffix = displayName?.substringAfterLast('.', "")
                ?.takeIf { it.isNotBlank() }
                ?.let { ".${it.replace(Regex("[^A-Za-z0-9]"), "")}" }
                ?: ".bin"
            val output = File.createTempFile("uqzela-share-", suffix, cacheDir)
            contentResolver.openInputStream(uri)?.use { input ->
                output.outputStream().use { outputStream -> input.copyTo(outputStream) }
            } ?: return null
            output.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        val projection = arrayOf(OpenableColumns.DISPLAY_NAME)
        val cursor: Cursor = contentResolver.query(uri, projection, null, null, null) ?: return null
        cursor.use {
            return if (it.moveToFirst()) it.getString(0) else null
        }
    }
}
