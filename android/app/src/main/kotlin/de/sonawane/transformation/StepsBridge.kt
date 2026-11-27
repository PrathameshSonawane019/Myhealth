package de.sonawane.transformation

import android.annotation.TargetApi
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.health.connect.AggregateRecordsRequest
import android.health.connect.AggregateRecordsResponse
import android.health.connect.HealthConnectException
import android.health.connect.HealthConnectManager
import android.health.connect.TimeInstantRangeFilter
import android.health.connect.datatypes.StepsRecord
import android.os.Build
import android.os.OutcomeReceiver
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.time.Instant

internal class StepsBridge(private val activity: Activity) {
    private var permissionRequest: MethodChannel.Result? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 34 || activity.packageName.endsWith(".fixtures")) {
            if (call.method == "read") result.success(mapOf("state" to "unavailable"))
            else result.error("unavailable", null, null)
            return
        }
        try {
            when (call.method) {
                "read" -> read(call, result)
                "allow" -> {
                    if (activity.getSystemService(HealthConnectManager::class.java) == null) {
                        result.error("unavailable", null, null)
                    } else if (hasReadAccess()) {
                        result.success(null)
                    } else if (permissionRequest != null) {
                        result.error("permission_in_progress", null, null)
                    } else {
                        permissionRequest = result
                        activity.requestPermissions(arrayOf(readSteps), requestCode)
                    }
                }
                "manage" -> {
                    activity.startActivity(Intent(HealthConnectManager.ACTION_MANAGE_HEALTH_PERMISSIONS).apply {
                        putExtra(Intent.EXTRA_PACKAGE_NAME, activity.packageName)
                    })
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            if (permissionRequest === result) permissionRequest = null
            if (call.method == "read") result.success(mapOf("state" to "failed"))
            else result.error("unavailable", null, null)
        }
    }

    fun permissionResult() {
        val result = permissionRequest ?: return
        permissionRequest = null
        result.success(null)
    }

    private fun hasReadAccess() = activity.checkSelfPermission(readSteps) == PackageManager.PERMISSION_GRANTED

    @TargetApi(34)
    private fun read(call: MethodCall, result: MethodChannel.Result) {
        val manager = activity.getSystemService(HealthConnectManager::class.java)
        if (manager == null) {
            result.success(mapOf("state" to "unavailable"))
            return
        }
        if (!hasReadAccess()) {
            result.success(mapOf("state" to "permission"))
            return
        }
        val start = requireNotNull(call.argument<Number>("start")).toLong()
        val end = requireNotNull(call.argument<Number>("end")).toLong()
        require(start >= 0 && end > start && end - start <= 26 * 60 * 60 * 1000L)
        val range = TimeInstantRangeFilter.Builder()
            .setStartTime(Instant.ofEpochMilli(start))
            .setEndTime(Instant.ofEpochMilli(end))
            .build()
        val total = StepsRecord.STEPS_COUNT_TOTAL
        val request = AggregateRecordsRequest.Builder<Long>(range).addAggregationType(total).build()
        val callback = object : OutcomeReceiver<AggregateRecordsResponse<Long>, HealthConnectException> {
            override fun onResult(response: AggregateRecordsResponse<Long>) {
                if (!hasReadAccess()) {
                    result.success(mapOf("state" to "permission"))
                    return
                }
                val count = response.get(total)
                result.success(if (count == null) mapOf("state" to "empty") else mapOf("state" to "ready", "count" to count))
            }

            override fun onError(error: HealthConnectException) {
                result.success(mapOf("state" to if (hasReadAccess()) "failed" else "permission"))
            }
        }
        try {
            manager.aggregate(request, activity.mainExecutor, callback)
        } catch (_: SecurityException) {
            result.success(mapOf("state" to if (hasReadAccess()) "failed" else "permission"))
        }
    }

    companion object {
        const val requestCode = 4293
        private const val readSteps = "android.permission.health.READ_STEPS"
    }
}
