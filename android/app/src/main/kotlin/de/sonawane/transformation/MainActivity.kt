package de.sonawane.transformation

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var permissionRequest: Pair<Int, MethodChannel.Result>? = null
    private val photoDecoder = Executors.newSingleThreadExecutor()
    private val voice by lazy { DeviceVoice(this) }
    private val audio by lazy { AudioBridge(this, photoDecoder) }
    private val steps by lazy { StepsBridge(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val secrets = GatewaySecrets(this)
        MethodChannel(messenger, "transformation/private").setMethodCallHandler(secrets::handle)
        MethodChannel(messenger, "transformation/voice").setMethodCallHandler(voice::handle)
        MethodChannel(messenger, "transformation/audio").setMethodCallHandler(audio::handle)
        MethodChannel(messenger, "transformation/steps").setMethodCallHandler(steps::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "transformation/local")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "storagePath" -> result.success(noBackupFilesDir.resolve("diary").absolutePath)
                    "cameraSettings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "decodeFoodBarcode" -> decodeFoodBarcode(call.arguments as? String, result)
                    "prepareFoodCrop" -> withPrivatePhoto(call.argument<String>("path"), result) { image ->
                        FoodPhotoCrop.prepare(image, requireNotNull(call.argument<List<Number>>("area")))
                    }
                    "reminderTime" -> result.success(HydrationReminder.minute(this))
                    "setReminder" -> setReminder(call.arguments as? Int, result)
                    "lastDrink" -> {
                        val time = (call.arguments as? Number)?.toLong() ?: 0L
                        HydrationReminder.setLastDrink(this, time)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun decodeFoodBarcode(path: String?, result: MethodChannel.Result) {
        withPrivatePhoto(path, result, FoodBarcode::read)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == AudioBridge.pickerCode) audio.pickerResult(resultCode, data)
    }

    private fun withPrivatePhoto(path: String?, result: MethodChannel.Result, action: (File) -> Any) {
        val profile = if (packageName.endsWith(".fixtures")) "fixtures" else "personal"
        photoDecoder.execute {
            try {
                val dir = noBackupFilesDir.resolve("diary/$profile-photos").canonicalFile
                val image = path?.let { File(it).canonicalFile }
                require(image != null && image.isFile && image.parentFile == dir)
                val output = action(image)
                runOnUiThread { result.success(output) }
            } catch (_: Exception) {
                runOnUiThread { result.error("unreadable", "The image could not be read.", null) }
            }
        }
    }

    override fun onDestroy() {
        voice.close()
        steps.permissionResult()
        photoDecoder.shutdown()
        super.onDestroy()
    }

    override fun onStop() {
        voice.pause()
        super.onStop()
    }

    private fun setReminder(minute: Int?, result: MethodChannel.Result) {
        if (minute == null) {
            HydrationReminder.setMinute(this, null)
            result.success(true)
            return
        }
        if (minute !in 0..1439 || packageName.endsWith(".fixtures")) {
            result.success(false)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            if (permissionRequest != null) {
                result.success(false)
                return
            }
            permissionRequest = minute to result
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 408)
            return
        }
        finishReminder(minute, result)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == StepsBridge.requestCode) {
            steps.permissionResult()
            return
        }
        if (requestCode == DeviceVoice.requestCode) {
            voice.permissionResult(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            return
        }
        if (requestCode != 408) return
        val (minute, result) = permissionRequest ?: return
        permissionRequest = null
        finishReminder(minute, result)
    }

    private fun finishReminder(minute: Int, result: MethodChannel.Result) {
        val allowed = getSystemService(NotificationManager::class.java).areNotificationsEnabled()
        if (allowed) HydrationReminder.setMinute(this, minute)
        result.success(allowed)
    }
}
