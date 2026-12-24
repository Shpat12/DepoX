package com.marketetos.app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "marketetos/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "allowed" -> result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls())
                "allow" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    result.success(null)
                }
                "install" -> install(File(call.arguments as String), result)
                else -> result.notImplemented()
            }
        }
    }

    /** Ia jep skedarin sistemit; përgjigjja vjen te [InstallStatus]. Pas suksesit Android-i e mbyll vetë aplikacionin. */
    private fun install(apk: File, result: MethodChannel.Result) {
        val main = Handler(Looper.getMainLooper())
        InstallStatus.answer?.error("cancelled", null, null)
        InstallStatus.answer = result
        thread {
            val installer = packageManager.packageInstaller
            var id = -1
            try {
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                // Vetëm ky aplikacion: një skedar tjetër refuzohet nga sistemi.
                params.setAppPackageName(packageName)
                params.setSize(apk.length())
                id = installer.createSession(params)
                installer.openSession(id).use { s ->
                    s.openWrite("marketetos", 0, apk.length()).use { out ->
                        apk.inputStream().use { it.copyTo(out, 1 shl 16) }
                        s.fsync(out)
                    }
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                    s.commit(PendingIntent.getBroadcast(this, id, Intent(this, InstallStatus::class.java), flags).intentSender)
                }
            } catch (e: Exception) {
                if (id >= 0) runCatching { installer.abandonSession(id) }
                main.post { InstallStatus.fail(if (e is java.io.IOException) "space" else "error", e.message) }
            }
        }
    }
}

class InstallStatus : BroadcastReceiver() {
    companion object {
        var answer: MethodChannel.Result? = null
        fun fail(code: String, message: String?) {
            answer?.error(code, message, null)
            answer = null
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                if (ask == null) fail("error", message) else context.startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS -> {
                answer?.success(null)
                answer = null
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> fail("cancelled", message)
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> fail("key", message)
            PackageInstaller.STATUS_FAILURE_STORAGE -> fail("space", message)
            else -> fail(if (message?.contains("UPDATE_INCOMPATIBLE") == true) "key" else "error", message)
        }
    }
}
