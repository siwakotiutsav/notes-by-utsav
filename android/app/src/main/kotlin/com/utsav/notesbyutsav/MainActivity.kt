package com.utsav.notesbyutsav

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.TextView
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * MainActivity for Notes by Utsav.
 *
 * - Extends FlutterFragmentActivity for biometric app-lock compatibility (local_auth).
 * - Enables unbuffered stylus MotionEvent dispatch for ultra-low Samsung S Pen latency.
 * - Provides a secure, user-approved Android APK update installer channel with
 *   package ID, version-code, and signing-certificate compatibility verification.
 */
class MainActivity : FlutterFragmentActivity() {

    private val stylusChannel = "com.utsav.notesbyutsav/stylus"
    private val keyboardChannel = "com.utsav.notesbyutsav/keyboard"
    private val updaterChannel = "com.utsav.notesbyutsav/updater"
    private val safChannel = "com.utsav.notesbyutsav/saf_sync"
    private var stylusMethodChannel: MethodChannel? = null
    private var pendingSafResult: MethodChannel.Result? = null
    private var unbufferedStylusEnabled: Boolean = true
    private var softKeyboardSuppressed: Boolean = false
    private var stylusPrimaryButtonDown: Boolean = false
    private var lastStylusButtonPressMs: Long = 0L

    companion object {
        // KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY introduced in Android 14 (API 34)
        private const val KEYCODE_STYLUS_PRIMARY = 308
        private const val MIN_DOUBLE_PRESS_MS = 65L
        private const val MAX_DOUBLE_PRESS_MS = 420L
        private const val REQUEST_CODE_OPEN_DOCUMENT_TREE = 42071
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        stylusMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, stylusChannel)
        stylusMethodChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setUnbufferedStylus" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        unbufferedStylusEnabled = enabled
                        result.success(true)
                    }
                    "getDeviceInfo" -> {
                        result.success(buildStylusCapabilities())
                    }
                    "getStylusCapabilities" -> {
                        result.success(buildStylusCapabilities())
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, keyboardChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSoftKeyboardSuppressed" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        softKeyboardSuppressed = enabled
                        applySoftKeyboardPolicy()
                        result.success(true)
                    }
                    "hideSoftKeyboardNow" -> {
                        hideSoftKeyboardInternal()
                        result.success(true)
                    }
                    "isSoftKeyboardSuppressed" -> {
                        result.success(softKeyboardSuppressed)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledVersion" -> {
                        try {
                            val pkgInfo = getCurrentPackageInfo()
                            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pkgInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pkgInfo.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (pkgInfo.versionName ?: "1.1.0"),
                                    "versionCode" to versionCode,
                                    "packageName" to packageName,
                                )
                            )
                        } catch (e: Exception) {
                            result.error("VERSION_ERROR", e.message, null)
                        }
                    }
                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openUnknownSourcesSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            )
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                        }
                        result.success(true)
                    }
                    "verifyApkCompatibility" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath.isNullOrBlank() || !File(apkPath).exists()) {
                            result.success(
                                mapOf("compatible" to false, "reason" to "Downloaded APK file not found.")
                            )
                        } else {
                            result.success(verifyDownloadedApk(apkPath))
                        }
                    }
                    "installApk" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath.isNullOrBlank() || !File(apkPath).exists()) {
                            result.error("MISSING_APK", "APK file not found", null)
                        } else {
                            try {
                                val file = File(apkPath)
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.fileprovider",
                                    file
                                )
                                val intent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("INSTALL_ERROR", e.message, null)
                            }
                        }
                    }
                    "openExternalUrl" -> {
                        val url = call.argument<String>("url")
                        if (url != null && url.startsWith("https://")) {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, safChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickSyncFolder" -> {
                        if (pendingSafResult != null) {
                            result.error("SAF_BUSY", "A folder picker is already open.", null)
                            return@setMethodCallHandler
                        }
                        pendingSafResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQUEST_CODE_OPEN_DOCUMENT_TREE)
                    }
                    "hasPersistedPermission" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        if (treeUriStr.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            result.success(checkSafTreePermission(treeUriStr))
                        }
                    }
                    "writeNoteFile" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        val fileName = call.argument<String>("fileName")
                        val content = call.argument<String>("content") ?: ""
                        if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank()) {
                            result.error("SAF_INVALID_ARGS", "Missing treeUri or fileName.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            writeSafNoteFile(treeUriStr, fileName, content)
                            result.success(true)
                        } catch (e: SecurityException) {
                            result.error("SAF_PERMISSION_REVOKED", e.message ?: "Folder permission revoked.", null)
                        } catch (e: Exception) {
                            result.error("SAF_WRITE_ERROR", e.message ?: "Could not write note file.", null)
                        }
                    }
                    "deleteNoteFile" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        val fileName = call.argument<String>("fileName")
                        if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank()) {
                            result.error("SAF_INVALID_ARGS", "Missing treeUri or fileName.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            deleteSafNoteFile(treeUriStr, fileName)
                            result.success(true)
                        } catch (e: SecurityException) {
                            result.error("SAF_PERMISSION_REVOKED", e.message ?: "Folder permission revoked.", null)
                        } catch (e: Exception) {
                            result.error("SAF_DELETE_ERROR", e.message ?: "Could not delete note file.", null)
                        }
                    }
                    "releaseSyncFolder" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        if (!treeUriStr.isNullOrBlank()) {
                            try {
                                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                                contentResolver.releasePersistableUriPermission(Uri.parse(treeUriStr), flags)
                            } catch (_: Exception) {
                                // Safely ignore if permission was already released.
                            }
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CODE_OPEN_DOCUMENT_TREE) {
            val callback = pendingSafResult
            pendingSafResult = null
            if (resultCode == RESULT_OK && data?.data != null) {
                val treeUri = data.data!!
                val takeFlags = (data.flags and
                    (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION))
                    .let { if (it == 0) Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION else it }
                try {
                    contentResolver.takePersistableUriPermission(treeUri, takeFlags)
                } catch (_: SecurityException) {
                    // Some providers grant temporary access even if persistable flag is omitted.
                }
                val doc = DocumentFile.fromTreeUri(this, treeUri)
                val displayName = doc?.name ?: treeUri.lastPathSegment ?: "Sync Folder"
                callback?.success(
                    mapOf(
                        "uri" to treeUri.toString(),
                        "displayName" to displayName,
                    )
                )
            } else {
                callback?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun checkSafTreePermission(treeUriStr: String): Boolean {
        return try {
            val uri = Uri.parse(treeUriStr)
            val hasGrant = contentResolver.persistedUriPermissions.any {
                it.uri == uri && it.isReadPermission && it.isWritePermission
            }
            val tree = DocumentFile.fromTreeUri(this, uri)
            hasGrant && tree != null && tree.exists() && tree.canWrite()
        } catch (_: Exception) {
            false
        }
    }

    private fun writeSafNoteFile(treeUriStr: String, fileName: String, content: String) {
        val uri = Uri.parse(treeUriStr)
        val tree = DocumentFile.fromTreeUri(this, uri)
        if (tree == null || !tree.exists() || !tree.canWrite()) {
            throw SecurityException("Sync folder access was revoked or folder is unavailable.")
        }
        val target = tree.findFile(fileName)
            ?: tree.createFile("application/json", fileName)
            ?: throw IllegalStateException("Could not create $fileName in sync folder.")
        contentResolver.openOutputStream(target.uri, "wt")?.use { out ->
            out.write(content.toByteArray(Charsets.UTF_8))
            out.flush()
        } ?: throw SecurityException("Unable to open output stream for $fileName.")
    }

    private fun deleteSafNoteFile(treeUriStr: String, fileName: String) {
        val uri = Uri.parse(treeUriStr)
        val tree = DocumentFile.fromTreeUri(this, uri)
        if (tree == null || !tree.exists() || !tree.canWrite()) {
            throw SecurityException("Sync folder access was revoked or folder is unavailable.")
        }
        tree.findFile(fileName)?.delete()
    }

    private fun getCurrentPackageInfo(): PackageInfo {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong())
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
        }
    }

    private fun extractSigningDigests(pkgInfo: PackageInfo): Set<String> {
        val digests = mutableSetOf<String>()
        val md = MessageDigest.getInstance("SHA-256")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = pkgInfo.signingInfo ?: return digests
            val sigs = if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
            sigs?.forEach { sig ->
                digests.add(md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) })
            }
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.signatures?.forEach { sig ->
                digests.add(md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) })
            }
        }
        return digests
    }

    private fun verifyDownloadedApk(apkPath: String): Map<String, Any> {
        return try {
            val installed = getCurrentPackageInfo()
            val archive = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageArchiveInfo(
                    apkPath,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong())
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                packageManager.getPackageArchiveInfo(apkPath, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageArchiveInfo(apkPath, PackageManager.GET_SIGNATURES)
            }

            if (archive == null) {
                return mapOf("compatible" to false, "reason" to "APK archive is invalid or corrupted.")
            }
            if (archive.packageName != packageName) {
                return mapOf(
                    "compatible" to false,
                    "reason" to "Package ID mismatch (${archive.packageName} != $packageName)."
                )
            }

            val installedCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                installed.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                installed.versionCode.toLong()
            }
            val archiveCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                archive.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                archive.versionCode.toLong()
            }
            if (archiveCode < installedCode) {
                return mapOf(
                    "compatible" to false,
                    "reason" to "APK version ($archiveCode) is older than installed version ($installedCode)."
                )
            }

            val installedDigests = extractSigningDigests(installed)
            val archiveDigests = extractSigningDigests(archive)
            if (installedDigests.isNotEmpty() &&
                archiveDigests.isNotEmpty() &&
                installedDigests.intersect(archiveDigests).isEmpty()
            ) {
                return mapOf(
                    "compatible" to false,
                    "reason" to "Signing certificate mismatch! Update rejected for your security."
                )
            }

            mapOf(
                "compatible" to true,
                "reason" to "Verified package ID, version code, and signing certificate match.",
                "apkVersionName" to (archive.versionName ?: ""),
                "apkVersionCode" to archiveCode,
            )
        } catch (e: Exception) {
            mapOf("compatible" to false, "reason" to "Verification failed: ${e.message}")
        }
    }

    private fun buildStylusCapabilities(): Map<String, Any> {
        val isSamsung = Build.MANUFACTURER.equals("samsung", ignoreCase = true)
        val hasStylusDevice = InputDevice.getDeviceIds().any { id ->
            val dev = InputDevice.getDevice(id)
            dev != null && (dev.sources and InputDevice.SOURCE_STYLUS) == InputDevice.SOURCE_STYLUS
        }
        val hasStylusFeature = packageManager.hasSystemFeature("android.hardware.stylus")
        val supportsSideButton = hasStylusDevice || hasStylusFeature || isSamsung
        val summary = if (supportsSideButton) {
            "Stylus side-button double-press (hover/near-screen via Android BUTTON_STYLUS_PRIMARY) is ready. " +
                "Away-from-screen Bluetooth Air Actions require Samsung's proprietary S Pen Remote SDK and are not bundled; " +
                "a 1-tap Pen/Eraser toolbar shortcut is always available as a fallback."
        } else {
            "No stylus hardware input device was detected on this Android device. " +
                "You can still switch between Pen and Eraser using the toolbar quick-toggle button."
        }
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "sdkInt" to Build.VERSION.SDK_INT,
            "isSamsung" to isSamsung,
            "hasStylusHardware" to (hasStylusDevice || hasStylusFeature),
            "supportsStylusSideButton" to supportsSideButton,
            "supportsAirActionsSdk" to false,
            "unbufferedStylusEnabled" to unbufferedStylusEnabled,
            "capabilitySummary" to summary,
        )
    }

    private fun recordStylusButtonPress(source: String) {
        val now = SystemClock.uptimeMillis()
        val elapsed = now - lastStylusButtonPressMs
        if (elapsed in MIN_DOUBLE_PRESS_MS..MAX_DOUBLE_PRESS_MS) {
            // Reset timer so triple-press doesn't fire twice accidentally
            lastStylusButtonPressMs = 0L
            stylusMethodChannel?.invokeMethod(
                "onStylusDoublePress",
                mapOf("timestampMs" to now, "source" to source)
            )
        } else if (elapsed >= MIN_DOUBLE_PRESS_MS || lastStylusButtonPressMs == 0L) {
            lastStylusButtonPressMs = now
        }
    }

    private fun inspectMotionEventForStylusButton(ev: MotionEvent, source: String) {
        val isPrimaryDown =
            (ev.buttonState and MotionEvent.BUTTON_STYLUS_PRIMARY) != 0 ||
                (ev.actionMasked == MotionEvent.ACTION_BUTTON_PRESS &&
                    ev.actionButton == MotionEvent.BUTTON_STYLUS_PRIMARY)

        if (isPrimaryDown && !stylusPrimaryButtonDown) {
            stylusPrimaryButtonDown = true
            recordStylusButtonPress(source)
        } else if (!isPrimaryDown && stylusPrimaryButtonDown) {
            stylusPrimaryButtonDown = false
        }
    }

    private fun applySoftKeyboardPolicy() {
        runOnUiThread {
            if (softKeyboardSuppressed) {
                window?.setSoftInputMode(
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN or
                        WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                )
                (currentFocus as? TextView)?.showSoftInputOnFocus = false
                hideSoftKeyboardInternal()
            } else {
                window?.setSoftInputMode(
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_UNSPECIFIED or
                        WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                )
                (currentFocus as? TextView)?.showSoftInputOnFocus = true
            }
        }
    }

    private fun hideSoftKeyboardInternal() {
        runOnUiThread {
            try {
                val targetView = currentFocus ?: window?.decorView
                if (targetView != null) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        window?.insetsController?.hide(WindowInsets.Type.ime())
                    }
                    val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                    imm?.hideSoftInputFromWindow(targetView.windowToken, 0)
                }
            } catch (_: Exception) {
                // Safely ignore if window token is not yet attached.
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // When a detachable Samsung Book Cover Keyboard is disconnected or folded back,
        // Android triggers a configuration change and often auto-shows the soft IME.
        if (softKeyboardSuppressed) {
            applySoftKeyboardPolicy()
            window?.decorView?.postDelayed({ if (softKeyboardSuppressed) hideSoftKeyboardInternal() }, 80L)
            window?.decorView?.postDelayed({ if (softKeyboardSuppressed) hideSoftKeyboardInternal() }, 240L)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && softKeyboardSuppressed) {
            applySoftKeyboardPolicy()
        }
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        inspectMotionEventForStylusButton(ev, "generic_motion")
        return super.dispatchGenericMotionEvent(ev)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KEYCODE_STYLUS_PRIMARY &&
            event.action == KeyEvent.ACTION_DOWN &&
            event.repeatCount == 0
        ) {
            recordStylusButtonPress("key_event")
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        inspectMotionEventForStylusButton(ev, "touch_motion")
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
