package com.aplayer.aplayer

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.app.DownloadManager
import android.content.Context
import android.os.Environment
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : AudioServiceActivity() {
    private var pending: MethodChannel.Result? = null

    private fun perms(): Array<String> =
        if (Build.VERSION.SDK_INT >= 33)
            arrayOf(Manifest.permission.READ_MEDIA_AUDIO, Manifest.permission.POST_NOTIFICATIONS)
        else arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)

    private fun granted(): Boolean =
        if (Build.VERSION.SDK_INT >= 23)
            checkSelfPermission(perms()[0]) == PackageManager.PERMISSION_GRANTED
        else true

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 77) {
            pending?.success(granted())
            pending = null
        }
    }

    private fun querySongs(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        val proj = arrayOf(
            MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST, MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID, MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATE_ADDED
        )
        val sel = "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND ${MediaStore.Audio.Media.DURATION} >= 10000"
        contentResolver.query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, proj, sel, null, null)?.use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getLong(0), "title" to c.getString(1), "artist" to c.getString(2),
                        "album" to c.getString(3), "albumId" to c.getLong(4), "duration" to c.getLong(5),
                        "date" to c.getLong(6)
                    )
                )
            }
        }
        return out
    }

    // صورة كل أغنية على حدة (من داخل ملفها) وتُحفظ كملف مؤقت لاستخدامها في التطبيق والإشعار
    private fun artFile(id: Long): String? {
        val dir = File(cacheDir, "art")
        dir.mkdirs()
        val f = File(dir, "$id.jpg")
        if (f.exists() && f.length() > 0) return f.absolutePath
        val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
        var bmp: Bitmap? = null
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(this, uri)
            val bytes = r.embeddedPicture
            if (bytes != null) {
                val o = BitmapFactory.Options()
                o.inJustDecodeBounds = true
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o)
                var s = 1
                while (o.outWidth / (s * 2) >= 600 && o.outHeight / (s * 2) >= 600) s *= 2
                val o2 = BitmapFactory.Options()
                o2.inSampleSize = s
                bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o2)
            }
        } catch (e: Exception) {
        } finally {
            try { r.release() } catch (e: Exception) {}
        }
        if (bmp == null && Build.VERSION.SDK_INT >= 29) {
            try { bmp = contentResolver.loadThumbnail(uri, Size(512, 512), null) } catch (e: Exception) {}
        }
        val b = bmp ?: return null
        return try {
            FileOutputStream(f).use { b.compress(Bitmap.CompressFormat.JPEG, 88, it) }
            f.absolutePath
        } catch (e: Exception) {
            null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aplayer/media").setMethodCallHandler { call, result ->
            when (call.method) {
                // Material You colours derived from the wallpaper (Android 12+).
                // Returns null on older Android so Dart uses its fallback accent.
                "dynamicColors" -> {
                    if (Build.VERSION.SDK_INT >= 31) {
                        fun c(id: Int): Long =
                            resources.getColor(id, theme).toLong() and 0xFFFFFFFFL
                        result.success(
                            mapOf(
                                "primaryDark" to c(android.R.color.system_accent1_200),
                                "onPrimaryDark" to c(android.R.color.system_accent1_800),
                                "secondaryDark" to c(android.R.color.system_accent2_200),
                                "tertiaryDark" to c(android.R.color.system_accent3_200),
                                "primaryLight" to c(android.R.color.system_accent1_600),
                                "onPrimaryLight" to c(android.R.color.system_accent1_0),
                                "secondaryLight" to c(android.R.color.system_accent2_600),
                                "tertiaryLight" to c(android.R.color.system_accent3_600)
                            )
                        )
                    } else {
                        result.success(null)
                    }
                }
                "check" -> result.success(granted())
                "request" -> {
                    if (granted()) result.success(true)
                    else {
                        pending = result
                        requestPermissions(perms(), 77)
                    }
                }
                "settings" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    result.success(true)
                }
                "songs" -> Thread {
                    try {
                        val l = querySongs()
                        runOnUiThread { result.success(l) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("ERR", e.message, null) }
                    }
                }.start()
                "art" -> {
                    val id = call.argument<Number>("id")?.toLong() ?: 0L
                    Thread {
                        val p = artFile(id)
                        runOnUiThread { result.success(p) }
                    }.start()
                }
                "getVolume" -> {
                    val am = getSystemService(AUDIO_SERVICE) as AudioManager
                    val mx = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    result.success(if (mx > 0) am.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / mx else 0.0)
                }
                "setVolume" -> {
                    try {
                        val am = getSystemService(AUDIO_SERVICE) as AudioManager
                        val mx = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        val v = call.argument<Double>("v") ?: 0.0
                        am.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(v * mx).toInt(), 0)
                    } catch (e: Exception) {}
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aplayer/downloader").setMethodCallHandler { call, result ->
            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            val prefs = getSharedPreferences("aplayer_downloads", Context.MODE_PRIVATE)
            when (call.method) {
                "enqueue" -> {
                    try {
                        val raw = call.argument<String>("url")?.trim().orEmpty()
                        val uri = Uri.parse(raw)
                        if (uri.scheme !in listOf("http", "https") || uri.host.isNullOrBlank()) {
                            result.error("BAD_URL", "رابط غير صالح", null)
                        } else {
                            val requestedName = call.argument<String>("fileName")?.trim().orEmpty()
                            val segment = if (requestedName.isNotBlank()) requestedName else Uri.decode(uri.lastPathSegment ?: "").substringAfterLast('/')
                            val safe = segment.replace(Regex("[^A-Za-z0-9._-]"), "_")
                                .take(120).ifBlank { "aplayer_${System.currentTimeMillis()}" }
                            val displayTitle = call.argument<String>("title")?.trim().orEmpty().ifBlank { safe }
                            val request = DownloadManager.Request(uri)
                                .setTitle(displayTitle.take(180))
                                .setDescription("Aplayer Downloader")
                                .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                                .setAllowedOverMetered(true)
                                .setAllowedOverRoaming(false)
                                .setDestinationInExternalPublicDir(Environment.DIRECTORY_MUSIC, "Aplayer/$safe")
                            val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                            headers.forEach { (name, value) ->
                                if (name.equals("Authorization", ignoreCase = true) || name.equals("User-Agent", ignoreCase = true)) {
                                    request.addRequestHeader(name, value)
                                }
                            }
                            val id = dm.enqueue(request)
                            val ids = prefs.getStringSet("ids", emptySet())!!.toMutableSet()
                            ids.add(id.toString())
                            prefs.edit().putStringSet("ids", ids).apply()
                            result.success(id)
                        }
                    } catch (e: Exception) {
                        result.error("ENQUEUE_FAILED", e.message, null)
                    }
                }
                "list" -> {
                    val ids = prefs.getStringSet("ids", emptySet())!!.mapNotNull { it.toLongOrNull() }
                    val rows = ArrayList<Map<String, Any?>>()
                    for (id in ids) {
                        val q = DownloadManager.Query().setFilterById(id)
                        dm.query(q)?.use { c ->
                            if (c.moveToFirst()) {
                                val status = c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
                                val downloaded = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR))
                                val total = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES))
                                val title = try { c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TITLE)) } catch (_: Exception) { "ملف وسائط" }
                                val state = when (status) {
                                    DownloadManager.STATUS_RUNNING -> "running"
                                    DownloadManager.STATUS_PENDING -> "pending"
                                    DownloadManager.STATUS_PAUSED -> "paused"
                                    DownloadManager.STATUS_SUCCESSFUL -> "success"
                                    DownloadManager.STATUS_FAILED -> "failed"
                                    else -> "unknown"
                                }
                                rows.add(mapOf("id" to id, "title" to title, "status" to state,
                                    "downloaded" to downloaded, "total" to total))
                            }
                        }
                    }
                    result.success(rows)
                }
                "cancel" -> {
                    val id = call.argument<Number>("id")?.toLong()
                    if (id != null) {
                        dm.remove(id)
                        val ids = prefs.getStringSet("ids", emptySet())!!.toMutableSet()
                        ids.remove(id.toString())
                        prefs.edit().putStringSet("ids", ids).apply()
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
