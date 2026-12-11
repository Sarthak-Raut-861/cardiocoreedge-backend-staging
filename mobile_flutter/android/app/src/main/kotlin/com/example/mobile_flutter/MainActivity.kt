package com.example.mobile_flutter

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.example.mobile_flutter/ble_permissions"
        private const val STORAGE_CHANNEL = "com.example.mobile_flutter/storage"
        private const val REQ_CODE_BLE_PERMS = 4102
    }

    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "ensurePermissions") {
                    handleEnsurePermissions(result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "getFilesDir") {
                    result.success(filesDir.absolutePath)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun requiredBlePermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT
            )
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun handleEnsurePermissions(result: MethodChannel.Result) {
        val perms = requiredBlePermissions()
        val missing = perms.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            result.success(
                mapOf(
                    "granted" to true,
                    "permanentlyDenied" to false,
                    "missing" to emptyList<String>()
                )
            )
            return
        }

        if (pendingResult != null) {
            result.error("IN_PROGRESS", "Permission request already in progress", null)
            return
        }
        pendingResult = result
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_CODE_BLE_PERMS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_CODE_BLE_PERMS) return

        val callback = pendingResult ?: return
        pendingResult = null

        val missing = mutableListOf<String>()
        var permanentlyDenied = false
        for (i in permissions.indices) {
            val granted = i < grantResults.size && grantResults[i] == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                missing.add(permissions[i])
                if (!ActivityCompat.shouldShowRequestPermissionRationale(this, permissions[i])) {
                    permanentlyDenied = true
                }
            }
        }

        callback.success(
            mapOf(
                "granted" to missing.isEmpty(),
                "permanentlyDenied" to permanentlyDenied,
                "missing" to missing
            )
        )
    }
}
