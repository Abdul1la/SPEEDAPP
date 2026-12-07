package com.example.new_project

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import java.security.MessageDigest
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Android 13+: the "warnings are on" notification of the background
        // GPS service only shows after the user allows notifications.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "speed_alert/notifications")
            .setMethodCallHandler { call, result ->
                if (call.method != "request") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT < 33) {
                    result.success(true)
                    return@setMethodCallHandler
                }
                val permission = Manifest.permission.POST_NOTIFICATIONS
                val granted = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
                if (!granted) requestPermissions(arrayOf(permission), 7)
                result.success(granted)
            }
        // Google's map needs Google Play services, and a recent enough copy.
        // Car screens such as BYD's often have none: the app then draws
        // Google's map pictures itself (lib/map/map_engine.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "speed_alert/maps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasGooglePlayServices" -> {
                        val status = try {
                            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this)
                        } catch (e: Exception) {
                            ConnectionResult.SERVICE_MISSING
                        }
                        result.success(status == ConnectionResult.SUCCESS)
                    }
                    "googleKey" -> result.success(googleKey())
                    else -> result.notImplemented()
                }
            }
    }

    /// The Google Maps key from the manifest (MAPS_API_KEY in
    /// android/local.properties), with this app's package name and signing
    /// fingerprint: Google checks those two when the key is limited to this
    /// Android app (headers X-Android-Package and X-Android-Cert).
    private fun googleKey(): Map<String, String>? = try {
        val info = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
        val key = info.metaData?.getString("com.google.android.geo.API_KEY")
        if (key.isNullOrBlank()) null else mapOf(
            "key" to key,
            "package" to packageName,
            "cert" to (signingFingerprint() ?: ""),
        )
    } catch (e: Exception) {
        null
    }

    private fun signingFingerprint(): String? {
        val certificate = if (Build.VERSION.SDK_INT >= 28) {
            val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            info.signingInfo?.apkContentsSigners?.firstOrNull()
        } else {
            @Suppress("DEPRECATION")
            val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
            @Suppress("DEPRECATION")
            info.signatures?.firstOrNull()
        } ?: return null
        return MessageDigest.getInstance("SHA-1").digest(certificate.toByteArray())
            .joinToString("") { "%02X".format(it) }
    }
}
