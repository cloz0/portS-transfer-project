package dev.transferproject.transfer_app

import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.content.pm.PackageManager
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val DIRECTORY_PICKER_REQUEST_CODE = 39873
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 39872
    }

    private val channelName = "ports/keepalive"
    private val shareChannelName = "ports/share"
    private val filesChannelName = "ports/files"
    private var shareChannel: MethodChannel? = null
    private var pendingDirectoryResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        if (
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(
                                arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
                                NOTIFICATION_PERMISSION_REQUEST_CODE,
                            )
                        }
                        val intent = Intent(this, PortSKeepAliveService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, PortSKeepAliveService::class.java))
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, filesChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "chooseReceiveDirectory" -> {
                        if (pendingDirectoryResult != null) {
                            result.error("BUSY", "Klasör seçici zaten açık", null)
                            return@setMethodCallHandler
                        }
                        pendingDirectoryResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                        }
                        startActivityForResult(intent, DIRECTORY_PICKER_REQUEST_CODE)
                    }
                    "copyFileToDirectory" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val treeUri = arguments?.get("treeUri") as? String
                        val sourcePath = arguments?.get("sourcePath") as? String
                        val fileName = arguments?.get("fileName") as? String
                        if (treeUri == null || sourcePath == null || fileName == null) {
                            result.error("INVALID_ARGUMENTS", "Dosya aktarım bilgileri eksik", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(copyFileToDirectory(treeUri, sourcePath, fileName))
                        } catch (error: Exception) {
                            result.error("COPY_FAILED", error.message, null)
                        }
                    }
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

    override fun onDestroy() {
        stopService(Intent(this, PortSKeepAliveService::class.java))
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != DIRECTORY_PICKER_REQUEST_CODE) return

        val result = pendingDirectoryResult ?: return
        pendingDirectoryResult = null
        if (resultCode != RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }

        val uri = data.data!!
        val takeFlags = data.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        try {
            contentResolver.takePersistableUriPermission(uri, takeFlags)
        } catch (_: SecurityException) {
            // Some providers do not offer persistable permissions; the current
            // activity grant is still usable for this session.
        }
        result.success(uri.toString())
    }

    private fun copyFileToDirectory(
        treeUriValue: String,
        sourcePath: String,
        requestedName: String,
    ): String {
        val source = File(sourcePath)
        require(source.isFile) { "Geçici dosya bulunamadı" }
        val treeUri = Uri.parse(treeUriValue)
        val parentDocumentUri = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        val fileName = uniqueDocumentName(treeUri, requestedName)
        val documentUri = DocumentsContract.createDocument(
            contentResolver,
            parentDocumentUri,
            "application/octet-stream",
            fileName,
        ) ?: error("Hedef klasörde dosya oluşturulamadı")

        try {
            source.inputStream().use { input ->
                contentResolver.openOutputStream(documentUri, "w")?.use { output ->
                    input.copyTo(output)
                } ?: error("Hedef dosya açılamadı")
            }
        } catch (error: Exception) {
            runCatching { DocumentsContract.deleteDocument(contentResolver, documentUri) }
            throw error
        }
        return fileName
    }

    private fun uniqueDocumentName(treeUri: Uri, requestedName: String): String {
        val existing = mutableSetOf<String>()
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        contentResolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            val nameIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext() && nameIndex >= 0) {
                existing += cursor.getString(nameIndex)
            }
        }

        var candidate = requestedName
        var index = 1
        val extensionIndex = requestedName.lastIndexOf('.')
        val stem = if (extensionIndex > 0) requestedName.substring(0, extensionIndex) else requestedName
        val extension = if (extensionIndex > 0) requestedName.substring(extensionIndex) else ""
        while (candidate in existing) {
            candidate = "$stem ($index)$extension"
            index++
        }
        return candidate
    }

    private fun copySharedFileToCache(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return null

        return try {
            val displayName = queryDisplayName(uri)
                ?.substringAfterLast('/')
                ?.substringAfterLast('\\')
                ?.replace(Regex("[^A-Za-z0-9._ -]"), "_")
                ?.trim()
                ?.take(180)
                ?.takeIf { it.isNotEmpty() }
                ?: "shared-file.bin"
            var output = File(cacheDir, "ports-share-$displayName")
            if (output.exists()) {
                output = File(cacheDir, "ports-share-${System.currentTimeMillis()}-$displayName")
            }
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
