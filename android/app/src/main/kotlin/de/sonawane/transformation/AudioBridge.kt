package de.sonawane.transformation

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

internal class AudioBridge(private val activity: Activity, private val io: Executor) {
    private var pendingPicker: MethodChannel.Result? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "pick" -> pick(call.arguments == true, result)
                "state" -> result.success(LocalAudioService.playback(activity))
                "play" -> {
                    val id = requireNotNull(call.argument<String>("id"))
                    val title = requireNotNull(call.argument<String>("title"))
                    val uri = Uri.parse(requireNotNull(call.argument<String>("uri")))
                    require(id.matches(Regex("[0-9a-f-]{36}")) && title.isNotBlank() && uri.scheme == "content")
                    activity.startForegroundService(Intent(activity, LocalAudioService::class.java).apply {
                        action = LocalAudioService.OPEN
                        putExtra("id", id)
                        putExtra("title", title.take(180))
                        data = uri
                    })
                    result.success(null)
                }
                "pause" -> {
                    LocalAudioService.live?.pausePlayback()
                    result.success(null)
                }
                "seek" -> {
                    LocalAudioService.live?.seek((call.arguments as? Number)?.toInt() ?: 0)
                    result.success(null)
                }
                "openPlaylist" -> {
                    val uri = Uri.parse(call.arguments as String)
                    require(uri.scheme == "https" && uri.host == "www.youtube.com" &&
                        uri.path == "/playlist" && uri.port == -1 && uri.userInfo == null &&
                        uri.getQueryParameters("list").singleOrNull()?.matches(Regex("[A-Za-z0-9_-]{8,128}")) == true)
                    activity.startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            val error = when (call.method) {
                "pick" -> "picker"
                "openPlaylist" -> "link"
                else -> "unavailable"
            }
            result.error(error, null, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun pick(multiple: Boolean, result: MethodChannel.Result) {
        check(pendingPicker == null)
        pendingPicker = result
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = "audio/*"
                addCategory(Intent.CATEGORY_OPENABLE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            }, pickerCode)
        } catch (error: Exception) {
            pendingPicker = null
            throw error
        }
    }

    fun pickerResult(resultCode: Int, data: Intent?) {
        val result = pendingPicker ?: return
        pendingPicker = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<Any>())
            return
        }
        val items = buildList {
            data.data?.let { add(it) }
            data.clipData?.let { clip ->
                for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let { add(it) }
            }
        }.distinct()
        io.execute {
            val selected = items.mapNotNull { uri ->
                try {
                    require(uri.scheme == "content")
                    val resolver = activity.contentResolver
                    resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                        if (it.moveToFirst()) it.getString(0) else null
                    }
                    mapOf("uri" to uri.toString(), "title" to (name?.takeIf(String::isNotBlank) ?: "Local audio"))
                } catch (_: Exception) {
                    null
                }
            }
            activity.runOnUiThread {
                if (selected.isEmpty()) result.error("picker", null, null)
                else result.success(selected)
            }
        }
    }

    companion object { const val pickerCode = 4292 }
}
