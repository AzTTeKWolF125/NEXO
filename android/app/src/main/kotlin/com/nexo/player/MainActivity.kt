package com.nexo.player

import android.app.Activity
import android.app.ActivityManager
import android.app.AlertDialog
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.text.InputType
import android.text.method.PasswordTransformationMethod
import android.util.Log
import android.util.Rational
import android.util.Size
import android.view.KeyEvent
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import androidx.core.view.WindowCompat
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import com.nexo.player.video.NexoVideoEngine
import com.nexo.player.video.NativePlayerPlatformViewFactory
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "NexoMainActivity"
        private const val LOCAL_MEDIA_PICK_REQUEST = 4301
        private const val PLAY_UPDATE_REQUEST = 4302
    }

    private val keyboardChannel = "nexo/keyboard"
    private val backChannelName = "nexo/back"
    private val nativePlayerActivityChannel = "nexo/native_player_activity"
    private val localMediaChannelName = "nexo/local_media"
    private val playUpdateChannelName = "nexo/play_update"
    private val watchNextChannelName = "nexo/watch_next"
    private val pictureInPictureChannelName = "nexo/picture_in_picture"
    private var backChannel: MethodChannel? = null
    private var pictureInPictureChannel: MethodChannel? = null
    private var pendingLocalMediaResult: MethodChannel.Result? = null
    private var pendingWatchLaunch: Map<String, String>? = null
    private var pictureInPicturePlaybackActive = false
    private var nativeDialogVisible = false
    private var lastNativeBackAt = 0L
    private val nativeBackDebounceMs = 150L
    private val preferredRenderMode by lazy {
        // En TV el reproductor nativo ya ocupa su propio SurfaceView. Mantener
        // tambien Flutter en un SurfaceView crea dos capas BLAST que algunos
        // firmwares sincronizan con microtemblores, por eso alli usamos una
        // TextureView para los controles. En telefonos/tablets conservamos el
        // SurfaceView estandar: ciertos dispositivos Android 16 entregan una
        // TextureView inicial de 0x0 y dejan toda la aplicacion en negro.
        val renderMode = if (isTvLikeDevice()) {
            RenderMode.texture
        } else {
            RenderMode.surface
        }
        Log.i(
            TAG,
            "preferredRenderMode=$renderMode manufacturer=${Build.MANUFACTURER} model=${Build.MODEL}",
        )
        renderMode
    }

    override fun getRenderMode(): RenderMode = preferredRenderMode

    override fun onPause() {
        if (!isChangingConfigurations && !isInPictureInPictureModeCompat()) {
            // Se ejecuta antes de que Android destruya la Surface de la
            // PlatformView. Es el punto seguro para soltar MediaCodec en
            // firmwares Unisoc que invalidan la Surface antes de onStop.
            NexoVideoEngine.instance.onAppBackgrounded()
        }
        super.onPause()
    }

    override fun onStop() {
        if (!isChangingConfigurations && !isInPictureInPictureModeCompat()) {
            NexoVideoEngine.instance.onAppBackgrounded()
        }
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        captureWatchLaunch(intent)
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWatchLaunch(intent)
    }

    override fun onUserLeaveHint() {
        if (
            Build.VERSION.SDK_INT in Build.VERSION_CODES.O until Build.VERSION_CODES.S &&
            pictureInPicturePlaybackActive &&
            !isTelevision()
        ) {
            enterPictureInPictureMode(buildPictureInPictureParams(autoEnter = false))
        }
        super.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pictureInPictureChannel?.invokeMethod(
            "stateChanged",
            mapOf("active" to isInPictureInPictureMode),
        )
        if (!isInPictureInPictureMode && isFinishing) {
            NexoVideoEngine.instance.onAppBackgrounded()
        }
    }

    override fun onDestroy() {
        if (isFinishing) {
            NexoVideoEngine.instance.onAppBackgrounded()
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nexo/device_resources",
        ).setMethodCallHandler { call, result ->
            if (call.method != "get") {
                result.notImplemented()
            } else {
                val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val memory = ActivityManager.MemoryInfo()
                manager.getMemoryInfo(memory)
                val processors = Runtime.getRuntime().availableProcessors()
                Log.i(TAG, "deviceResources ramMiB=${memory.totalMem / 1048576} cores=$processors lowRam=${manager.isLowRamDevice}")
                result.success(mapOf(
                    "totalMemoryBytes" to memory.totalMem,
                    "processors" to processors,
                    "lowRam" to manager.isLowRamDevice,
                    "androidUiModeTv" to ((resources.configuration.uiMode and
                        Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION),
                ))
            }
        }

        backChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            backChannelName,
        )
        captureWatchLaunch(intent)

        NexoVideoEngine.registerWith(
            flutterEngine.dartExecutor.binaryMessenger,
            applicationContext,
            flutterEngine.renderer.createSurfaceTexture(),
        )
        flutterEngine
            .platformViewsController
            .registry
            .registerViewFactory(
                "nexo/native_player_view",
                NativePlayerPlatformViewFactory(),
            )

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            keyboardChannel,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    showSoftKeyboard()
                    result.success(true)
                }
                "hide" -> {
                    hideSoftKeyboard()
                    result.success(true)
                }
                "editText" -> showTextInputDialog(call, result)
                else -> result.notImplemented()
            }
        }

        val watchNextManager = AndroidTvWatchNextManager(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            watchNextChannelName,
            StandardMethodCodec.INSTANCE,
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            when (call.method) {
                "upsert" -> result.success(watchNextManager.upsert(args))
                "remove" -> result.success(watchNextManager.remove(args))
                "reconcile" -> result.success(watchNextManager.reconcile(args))
                "consumeLaunchRequest" -> {
                    // Runs on the channel's background queue, including startup
                    // without an active account or any legacy playback history.
                    watchNextManager.reconcile()
                    runOnUiThread {
                        result.success(pendingWatchLaunch)
                        pendingWatchLaunch = null
                    }
                }
                else -> result.notImplemented()
            }
        }

        pictureInPictureChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            pictureInPictureChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setPlaybackActive" -> {
                        pictureInPicturePlaybackActive =
                            (call.arguments as? Map<*, *>)?.get("active") == true
                        updatePictureInPictureParams()
                        result.success(true)
                    }
                    "isActive" -> result.success(isInPictureInPictureModeCompat())
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            nativePlayerActivityChannel,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "continueHistory" -> {
                    val prefs = getSharedPreferences("nexo_tv", Context.MODE_PRIVATE)
                    result.success(prefs.getString("continue_history", "[]") ?: "[]")
                }
                "removeContinueHistory" -> {
                    removeContinueHistory(call, result)
                }
                "clearContinueHistory" -> {
                    val prefs = getSharedPreferences("nexo_tv", Context.MODE_PRIVATE)
                    prefs.edit().putString("continue_history", "[]").apply()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            localMediaChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> result.success(listLocalMedia())
                "pick" -> pickLocalMedia(result)
                "remove" -> {
                    removeLocalMedia((call.arguments as? Map<*, *>)?.get("uri") as? String ?: "")
                    result.success(true)
                }
                "thumbnail" -> {
                    val uri = (call.arguments as? Map<*, *>)?.get("uri") as? String ?: ""
                    result.success(loadLocalThumbnail(uri))
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            playUpdateChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "check" -> checkForPlayUpdate(result)
                "startImmediate" -> startImmediatePlayUpdate(result)
                "openStore" -> result.success(openPlayStore())
                else -> result.notImplemented()
            }
        }
    }

    private fun installerPackageName(): String? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching {
                packageManager.getInstallSourceInfo(packageName).installingPackageName
            }.getOrNull()
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstallerPackageName(packageName)
        }
    }

    private fun isInstalledFromPlay(): Boolean =
        installerPackageName() == "com.android.vending"

    private fun isTelevision(): Boolean =
        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)

    private fun captureWatchLaunch(launchIntent: Intent?) {
        val data = launchIntent?.data ?: return
        if (data.scheme != "nexo" || data.host != "watch") return
        val id = data.getQueryParameter("id").orEmpty()
        val type = data.getQueryParameter("type").orEmpty()
        if (id.isBlank() || type.isBlank()) return
        pendingWatchLaunch = buildMap {
            put("id", id)
            put("type", type)
            put("account", data.getQueryParameter("account").orEmpty())
            data.getQueryParameter("parentId")?.takeIf { it.isNotBlank() }?.let {
                put("parentId", it)
            }
        }
    }

    private fun isInPictureInPictureModeCompat(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode

    private fun buildPictureInPictureParams(autoEnter: Boolean): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun updatePictureInPictureParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || isTelevision()) return
        setPictureInPictureParams(
            buildPictureInPictureParams(
                autoEnter = pictureInPicturePlaybackActive,
            ),
        )
    }

    private fun unsupportedUpdateStatus(installedFromPlay: Boolean) = mapOf(
        "supported" to false,
        "installedFromPlay" to installedFromPlay,
        "available" to false,
    )

    private fun checkForPlayUpdate(result: MethodChannel.Result) {
        val installedFromPlay = isInstalledFromPlay()
        if (!installedFromPlay || isTelevision()) {
            result.success(unsupportedUpdateStatus(installedFromPlay))
            return
        }
        val manager = AppUpdateManagerFactory.create(this)
        manager.appUpdateInfo
            .addOnSuccessListener { info ->
                val available =
                    info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE ||
                        info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                result.success(
                    mapOf(
                        "supported" to true,
                        "installedFromPlay" to true,
                        "available" to available,
                        "availableVersionCode" to info.availableVersionCode(),
                        "immediateAllowed" to info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE),
                    ),
                )
            }
            .addOnFailureListener { error ->
                Log.w(TAG, "Play update check failed", error)
                result.error("play_update_check", error.message, null)
            }
    }

    private fun startImmediatePlayUpdate(result: MethodChannel.Result) {
        if (!isInstalledFromPlay() || isTelevision()) {
            result.success(false)
            return
        }
        val manager = AppUpdateManagerFactory.create(this)
        manager.appUpdateInfo
            .addOnSuccessListener { info ->
                val available =
                    (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE ||
                        info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) &&
                        info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)
                if (!available) {
                    result.success(false)
                    return@addOnSuccessListener
                }
                val started = runCatching {
                    manager.startUpdateFlowForResult(
                        info,
                        this,
                        AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build(),
                        PLAY_UPDATE_REQUEST,
                    )
                }.getOrElse {
                    Log.w(TAG, "Could not start Play update", it)
                    false
                }
                result.success(started)
            }
            .addOnFailureListener { error ->
                Log.w(TAG, "Play update start failed", error)
                result.success(false)
            }
    }

    private fun openPlayStore(): Boolean {
        val market = Uri.parse("market://details?id=$packageName")
        val web = Uri.parse("https://play.google.com/store/apps/details?id=$packageName")
        return runCatching {
            startActivity(
                Intent(Intent.ACTION_VIEW, market).apply {
                    setPackage("com.android.vending")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
            true
        }.getOrElse {
            runCatching {
                startActivity(
                    Intent(Intent.ACTION_VIEW, web).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    },
                )
                true
            }.getOrDefault(false)
        }
    }

    private fun removeContinueHistory(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
        val targetId = (args["id"] as? String ?: "").trim()
        val targetType = (args["type"] as? String ?: "").trim()
        val targetUrl = (args["url"] as? String ?: "").trim()
        val targetParentId = (args["parentId"] as? String ?: "").trim()
        val targetAccountKey = (args["accountKey"] as? String ?: "").trim()
        val prefs = getSharedPreferences("nexo_tv", Context.MODE_PRIVATE)

        try {
            val source = org.json.JSONArray(prefs.getString("continue_history", "[]") ?: "[]")
            val resultArray = org.json.JSONArray()
            for (i in 0 until source.length()) {
                val item = source.optJSONObject(i) ?: continue
                val id = item.optString("id", "").trim()
                val type = item.optString("type", "").trim()
                val url = item.optString("url", "").trim()
                val parentId = item.optString("parentId", "").trim()
                val accountKey = item.optString("accountKey", "").trim()

                val sameEpisode = targetId.isNotEmpty() && targetId == id &&
                    (targetType.isEmpty() || targetType == type)
                val sameUrl = targetUrl.isNotEmpty() && targetUrl == url &&
                    (targetType.isEmpty() || targetType == type)
                val sameSeries = targetType == "series" && targetParentId.isNotEmpty() &&
                    targetParentId == parentId
                val sameAccount = targetAccountKey.isEmpty() || targetAccountKey == accountKey
                if ((!sameEpisode && !sameUrl && !sameSeries) || !sameAccount) {
                    resultArray.put(item)
                }
            }
            prefs.edit().putString("continue_history", resultArray.toString()).apply()
            result.success(true)
        } catch (e: Exception) {
            Log.w(TAG, "removeContinueHistory failed", e)
            result.success(false)
        }
    }

    private fun localMediaPrefs() = getSharedPreferences("nexo_local_media", Context.MODE_PRIVATE)

    private fun listLocalMedia(): List<Map<String, Any?>> {
        val raw = localMediaPrefs().getString("items", "[]") ?: "[]"
        val result = ArrayList<Map<String, Any?>>()
        try {
            val array = JSONArray(raw)
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                val uri = item.optString("uri", "")
                if (uri.isBlank()) continue
                result.add(
                    mapOf(
                        "uri" to uri,
                        "name" to item.optString("name", "Archivo local"),
                        "mimeType" to item.optString("mimeType", ""),
                        "sizeBytes" to item.optLong("sizeBytes", 0L),
                    ),
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "listLocalMedia failed", e)
        }
        return result
    }

    private fun pickLocalMedia(result: MethodChannel.Result) {
        if (pendingLocalMediaResult != null) {
            result.error("busy", "Ya hay un selector abierto", null)
            return
        }

        fun mediaIntent(action: String, persistable: Boolean) = Intent(action).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("video/*", "image/*", "audio/*"),
            )
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (persistable) addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }

        // Algunos TV box no incluyen DocumentsUI para ACTION_OPEN_DOCUMENT,
        // aunque sí ofrecen Photo Picker o su explorador con GET_CONTENT.
        // Elegimos el primer selector realmente resoluble para que Data Local
        // funcione sin solicitar acceso completo al almacenamiento.
        val openDocument = mediaIntent(Intent.ACTION_OPEN_DOCUMENT, persistable = true)
        val getContent = mediaIntent(Intent.ACTION_GET_CONTENT, persistable = false)
        val intent = when {
            openDocument.resolveActivity(packageManager) != null -> openDocument
            getContent.resolveActivity(packageManager) != null -> getContent
            else -> null
        }
        if (intent == null) {
            result.error(
                "picker_unavailable",
                "Este dispositivo no tiene un explorador de archivos compatible",
                null,
            )
            return
        }

        pendingLocalMediaResult = result
        try {
            startActivityForResult(intent, LOCAL_MEDIA_PICK_REQUEST)
        } catch (e: Exception) {
            pendingLocalMediaResult = null
            result.error("picker_unavailable", "No se pudo abrir archivos locales", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == LOCAL_MEDIA_PICK_REQUEST) {
            val result = pendingLocalMediaResult
            pendingLocalMediaResult = null
            if (result == null) {
                super.onActivityResult(requestCode, resultCode, data)
                return
            }
            if (resultCode != Activity.RESULT_OK || data == null) {
                result.success(listLocalMedia())
                return
            }

            val selected = ArrayList<Map<String, Any?>>()
            val uris = ArrayList<Uri>()
            val clipData = data.clipData
            if (clipData != null) {
                for (i in 0 until clipData.itemCount) {
                    clipData.getItemAt(i)?.uri?.let { uris.add(it) }
                }
            } else {
                data.data?.let { uris.add(it) }
            }

            for (uri in uris) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                } catch (e: Exception) {
                    Log.w(TAG, "persist uri permission failed uri=$uri", e)
                }
                selected.add(localMediaInfo(uri))
            }
            persistLocalMedia(selected)
            result.success(listLocalMedia())
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun persistLocalMedia(selected: List<Map<String, Any?>>) {
        val byUri = LinkedHashMap<String, Map<String, Any?>>()
        for (item in listLocalMedia()) {
            val uri = item["uri"] as? String ?: continue
            byUri[uri] = item
        }
        for (item in selected) {
            val uri = item["uri"] as? String ?: continue
            byUri[uri] = item
        }

        val array = JSONArray()
        for (item in byUri.values) {
            array.put(
                JSONObject()
                    .put("uri", item["uri"] ?: "")
                    .put("name", item["name"] ?: "Archivo local")
                    .put("mimeType", item["mimeType"] ?: "")
                    .put("sizeBytes", item["sizeBytes"] ?: 0L),
            )
        }
        localMediaPrefs().edit().putString("items", array.toString()).apply()
    }

    private fun removeLocalMedia(uri: String) {
        if (uri.isBlank()) return
        val remaining = listLocalMedia().filter { it["uri"] != uri }
        persistOnlyLocalMedia(remaining)
        try {
            contentResolver.releasePersistableUriPermission(
                Uri.parse(uri),
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: Exception) {
        }
    }

    private fun persistOnlyLocalMedia(items: List<Map<String, Any?>>) {
        val array = JSONArray()
        for (item in items) {
            array.put(
                JSONObject()
                    .put("uri", item["uri"] ?: "")
                    .put("name", item["name"] ?: "Archivo local")
                    .put("mimeType", item["mimeType"] ?: "")
                    .put("sizeBytes", item["sizeBytes"] ?: 0L),
            )
        }
        localMediaPrefs().edit().putString("items", array.toString()).apply()
    }

    private fun localMediaInfo(uri: Uri): Map<String, Any?> {
        var name = uri.lastPathSegment ?: "Archivo local"
        var size = 0L
        var mime = contentResolver.getType(uri) ?: ""

        try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (cursor.moveToFirst()) {
                    if (nameIndex >= 0) {
                        name = cursor.getString(nameIndex) ?: name
                    }
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                        size = cursor.getLong(sizeIndex)
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "localMediaInfo query failed uri=$uri", e)
        }

        if (mime.isBlank()) {
            val lower = name.lowercase()
            mime = when {
                lower.endsWith(".mp4") || lower.endsWith(".mkv") ||
                    lower.endsWith(".avi") || lower.endsWith(".mov") -> "video/*"
                lower.endsWith(".mp3") || lower.endsWith(".aac") ||
                    lower.endsWith(".wav") || lower.endsWith(".m4a") -> "audio/*"
                lower.endsWith(".jpg") || lower.endsWith(".jpeg") ||
                    lower.endsWith(".png") || lower.endsWith(".webp") -> "image/*"
                else -> "application/octet-stream"
            }
        }

        return mapOf(
            "uri" to uri.toString(),
            "name" to name,
            "mimeType" to mime,
            "sizeBytes" to size,
        )
    }

    private fun loadLocalThumbnail(rawUri: String): ByteArray? {
        if (rawUri.isBlank()) return null
        val uri = Uri.parse(rawUri)
        return try {
            val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentResolver.loadThumbnail(uri, Size(420, 300), null)
            } else {
                android.provider.MediaStore.Images.Media.getBitmap(contentResolver, uri)
            }
            bitmapToJpeg(bitmap)
        } catch (e: Exception) {
            Log.w(TAG, "loadLocalThumbnail failed uri=$rawUri", e)
            null
        }
    }

    private fun bitmapToJpeg(bitmap: Bitmap): ByteArray {
        val output = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, output)
        return output.toByteArray()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (!nativeDialogVisible &&
            (event.keyCode == KeyEvent.KEYCODE_BACK || event.keyCode == KeyEvent.KEYCODE_ESCAPE)
        ) {
            Log.d(TAG, "back_key code=${event.keyCode} action=${event.action} repeat=${event.repeatCount}")
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                notifyFlutterBack("dispatch")
            }
            return true
        }

        return super.dispatchKeyEvent(event)
    }

    @Deprecated("Deprecated in Android API")
    override fun onBackPressed() {
        if (nativeDialogVisible) {
            super.onBackPressed()
            return
        }
        notifyFlutterBack("onBackPressed")
    }

    private fun notifyFlutterBack(source: String) {
        // AppBackHandler is always registered and owns the player interceptor.
        // Calling a player-only channel first queues the first BACK indefinitely
        // when no player route has registered a handler yet.
        val now = android.os.SystemClock.uptimeMillis()
        if (now - lastNativeBackAt < nativeBackDebounceMs) {
            Log.d(TAG, "back_key ignored_duplicate source=$source delta=${now - lastNativeBackAt}")
            return
        }
        lastNativeBackAt = now
        Log.d(TAG, "back_key notify_flutter source=$source")
        backChannel?.invokeMethod("back", null)
    }

    private fun isTvLikeDevice(): Boolean {
        val manager = getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
        val modeType = manager?.currentModeType
        if (modeType == android.content.res.Configuration.UI_MODE_TYPE_TELEVISION) {
            return true
        }

        val manufacturer = Build.MANUFACTURER.lowercase()
        val model = Build.MODEL.lowercase()
        return packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION) ||
            manufacturer.contains("amazon") ||
            model.startsWith("aft") ||
            model.contains("fire")
    }

    private fun showSoftKeyboard() {
        val targetView = currentFocus ?: window.decorView.rootView
        targetView.post {
            targetView.requestFocus()
            val inputManager =
                getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            val shown = inputManager.showSoftInput(targetView, InputMethodManager.SHOW_FORCED)
            if (!shown) {
                inputManager.toggleSoftInput(InputMethodManager.SHOW_FORCED, 0)
            }
        }
    }

    private fun hideSoftKeyboard() {
        val targetView = currentFocus ?: window.decorView.rootView
        val inputManager =
            getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        inputManager.hideSoftInputFromWindow(targetView.windowToken, 0)
    }

    private fun showTextInputDialog(call: MethodCall, result: MethodChannel.Result) {
        runOnUiThread {
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            val title = args["title"] as? String ?: "Editar"
            val initialValue = args["initialValue"] as? String ?: ""
            val hint = args["hint"] as? String ?: ""
            val keyboardType = args["keyboardType"] as? String ?: "text"
            val obscureText = args["obscureText"] as? Boolean ?: false
            val preserveWhitespace = args["preserveWhitespace"] == true ||
                obscureText || keyboardType == "password"
            val imeAction = args["imeAction"] as? String ?: "done"

            var completed = false
            fun finish(value: String?) {
                if (completed) return
                completed = true
                result.success(value)
            }

            val editText = EditText(this).apply {
                setText(initialValue)
                setHint(hint)
                setSingleLine(true)
                setSelectAllOnFocus(false)
                textSize = 18f
                inputType = inputTypeFor(keyboardType, obscureText)
                imeOptions =
                    imeOptionsFor(imeAction) or
                        EditorInfo.IME_FLAG_NO_FULLSCREEN or
                        EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
                if (obscureText || keyboardType == "password") {
                    transformationMethod = PasswordTransformationMethod.getInstance()
                }
                inputType =
                    inputType and InputType.TYPE_TEXT_FLAG_CAP_SENTENCES.inv() and
                        InputType.TYPE_TEXT_FLAG_CAP_WORDS.inv() and
                        InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS.inv()
                setSelection(text?.length ?: 0)
            }

            val horizontalPadding = dp(24)
            val topPadding = dp(12)
            val container = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(horizontalPadding, topPadding, horizontalPadding, 0)
                addView(
                    editText,
                    LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    ),
                )
            }

            val dialog = AlertDialog.Builder(this)
                .setTitle(title)
                .setView(container)
                .setNegativeButton("Cancelar", null)
                .setPositiveButton("Listo", null)
                .create()

            editText.setOnEditorActionListener { _, actionId, _ ->
                if (
                    actionId == EditorInfo.IME_ACTION_DONE ||
                    actionId == EditorInfo.IME_ACTION_NEXT ||
                    actionId == EditorInfo.IME_ACTION_SEARCH
                ) {
                    val raw = editText.text?.toString().orEmpty()
                    val value = if (preserveWhitespace) raw else raw.trim()
                    dialog.dismiss()
                    finish(value)
                    true
                } else {
                    false
                }
            }

            dialog.setOnShowListener {
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                    val raw = editText.text?.toString().orEmpty()
                    val value = if (preserveWhitespace) raw else raw.trim()
                    dialog.dismiss()
                    finish(value)
                }
                dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener {
                    dialog.dismiss()
                    finish(null)
                }

                dialog.window?.setSoftInputMode(
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                        WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE,
                )
                editText.requestFocus()
                editText.postDelayed({ showKeyboardFor(editText) }, 120)
                editText.postDelayed({ showKeyboardFor(editText) }, 420)
            }

            dialog.setOnCancelListener { finish(null) }
            dialog.setOnDismissListener {
                nativeDialogVisible = false
                finish(null)
            }
            nativeDialogVisible = true
            dialog.show()
        }
    }

    private fun inputTypeFor(keyboardType: String, obscureText: Boolean): Int {
        if (obscureText || keyboardType == "password") {
            return InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_VARIATION_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        }

        return when (keyboardType) {
            "url" -> InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_VARIATION_URI or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            "search" -> InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            else -> InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        }
    }

    private fun imeOptionsFor(imeAction: String): Int {
        return when (imeAction) {
            "next" -> EditorInfo.IME_ACTION_NEXT
            "search" -> EditorInfo.IME_ACTION_SEARCH
            else -> EditorInfo.IME_ACTION_DONE
        }
    }

    private fun showKeyboardFor(editText: EditText) {
        editText.requestFocus()
        val inputManager = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        val shown = inputManager.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
        if (!shown) {
            inputManager.showSoftInput(editText, InputMethodManager.SHOW_FORCED)
        }
    }

    private fun dp(value: Int): Int {
        return (value * resources.displayMetrics.density).toInt()
    }
}
