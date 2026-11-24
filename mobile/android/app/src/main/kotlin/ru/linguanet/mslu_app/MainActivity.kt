package ru.linguanet.mslu_app

import android.app.ActivityManager
import android.content.Context
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FragmentActivity нужна для системного окна биометрии (local_auth)
class MainActivity : FlutterFragmentActivity() {
    // Сведения об устройстве для экономной графики (lib/core/perf.dart): слабый телефон — без размытия и пульса.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mslu/device").setMethodCallHandler { call, result ->
            if (call.method != "info") return@setMethodCallHandler result.notImplemented()
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
            result.success(mapOf(
                "lowRam" to am.isLowRamDevice,
                "memMb" to (mem.totalMem / (1024 * 1024)).toInt(),
                "cores" to Runtime.getRuntime().availableProcessors(),
            ))
        }
    }
}
