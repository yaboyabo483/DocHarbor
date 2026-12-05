package com.docharbor.docharbor

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 下载落盘：Android 10+ 走 MediaStore 公共 Download 目录（不需要权限）；
 * Android 9 及以下写公共目录，首次会申请 WRITE_EXTERNAL_STORAGE。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "docharbor/downloads"
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasWritePermission" -> result.success(hasWritePermission())
                    "requestWritePermission" -> requestWritePermission(result)
                    "saveFile" -> {
                        val tempPath = call.argument<String>("tempPath")
                        val fileName = call.argument<String>("fileName")
                        val relativeDir = call.argument<String>("relativeDir") ?: "Download/DocHarbor"
                        val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                        if (tempPath == null || fileName == null) {
                            result.error("bad_args", "缺少临时文件或文件名", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val saved = saveFile(tempPath, fileName, relativeDir, mime)
                                runOnUiThread { result.success(saved) }
                            } catch (e: SecurityException) {
                                runOnUiThread { result.error("permission_required", e.message, null) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("save_failed", e.message, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasWritePermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestWritePermission(result: MethodChannel.Result) {
        if (hasWritePermission()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("pending", "已有权限请求在等待结果", null)
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            9101,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 9101) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun saveFile(
        tempPath: String,
        fileName: String,
        relativeDir: String,
        mime: String,
    ): String {
        val temp = File(tempPath)
        if (!temp.exists()) throw IllegalStateException("临时文件不存在")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val dir = relativeDir.trim('/').ifEmpty { "Download/DocHarbor" }
            val resolver = contentResolver
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$dir/")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values)
                ?: throw IllegalStateException("无法在公共下载目录创建文件")
            try {
                resolver.openOutputStream(uri, "w").use { out ->
                    if (out == null) throw IllegalStateException("无法写入下载文件")
                    temp.inputStream().use { input -> input.copyTo(out) }
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw e
            }
            val publicPath = Environment.getExternalStorageDirectory().absolutePath +
                "/" + dir.trim('/') + "/" + fileName
            return publicPath
        }

        if (!hasWritePermission()) throw SecurityException("需要存储权限")
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        var sub = relativeDir.replace('\\', '/').trim('/')
        if (sub.startsWith("Download/")) sub = sub.removePrefix("Download/")
        if (sub == "Download") sub = ""
        val targetDir = if (sub.isEmpty()) downloads else File(downloads, sub)
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            throw IllegalStateException("无法创建下载目录")
        }
        var target = File(targetDir, fileName)
        if (target.exists()) {
            val dot = fileName.lastIndexOf('.')
            val base = if (dot > 0) fileName.substring(0, dot) else fileName
            val ext = if (dot > 0) fileName.substring(dot) else ""
            var i = 1
            while (target.exists() && i < 1000) {
                target = File(targetDir, "$base ($i)$ext")
                i++
            }
        }
        temp.inputStream().use { input ->
            target.outputStream().use { out -> input.copyTo(out) }
        }
        return target.absolutePath
    }
}
