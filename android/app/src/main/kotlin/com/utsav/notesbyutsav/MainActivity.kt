package com.utsav.notesbyutsav

import android.os.Build
import android.os.Bundle
import android.view.InputDevice
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity for Notes by Utsav.
 *
 * Extends FlutterFragmentActivity for biometric app-lock compatibility (local_auth)
 * and enables unbuffered stylus MotionEvent dispatch for ultra-low Samsung S Pen latency.
 */
class MainActivity : FlutterFragmentActivity() {

    private val stylusChannel = "com.utsav.notesbyutsav/stylus"
    private var unbufferedStylusEnabled: Boolean = true

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, stylusChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setUnbufferedStylus" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        unbufferedStylusEnabled = enabled
                        result.success(true)
                    }
                    "getDeviceInfo" -> {
                        result.success(
                            mapOf(
                                "manufacturer" to Build.MANUFACTURER,
                                "model" to Build.MODEL,
                                "sdkInt" to Build.VERSION.SDK_INT,
                                "isSamsung" to Build.MANUFACTURER.equals("samsung", ignoreCase = true),
                                "unbufferedStylusEnabled" to unbufferedStylusEnabled,
                            )
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (unbufferedStylusEnabled && ev.actionMasked == MotionEvent.ACTION_DOWN) {
            val isStylus = ev.getToolType(0) == MotionEvent.TOOL_TYPE_STYLUS ||
                ev.getToolType(0) == MotionEvent.TOOL_TYPE_ERASER ||
                (ev.source and InputDevice.SOURCE_STYLUS) == InputDevice.SOURCE_STYLUS
            if (isStylus) {
                // Request immediate unbuffered motion delivery for lower S Pen ink latency.
                window?.decorView?.requestUnbufferedDispatch(ev)
            }
        }
        return super.dispatchTouchEvent(ev)
    }
}
