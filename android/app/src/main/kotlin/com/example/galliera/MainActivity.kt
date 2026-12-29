package com.example.galliera

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    /// Saat true (viewer terbuka), tombol volume fisik ditangani di sini
    /// tanpa panel volume sistem; Flutter menampilkan indikatornya sendiri
    /// lewat listener volume.
    private var interceptVolumeKeys = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Izinkan konten digambar di area poni/punch-hole pada sisi pendek
        // layar, baik system bar tampil maupun tersembunyi. Tanpa ini, mode
        // default membuat jendela menyusut di bawah poni saat status bar
        // disembunyikan (viewer video imersif) dan melebar lagi saat bar
        // muncul, sehingga video naik-turun di posisi portrait.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        requestHighRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    /// Pilih `Display.Mode` dengan refresh rate tertinggi pada resolusi fisik
    /// yang sama dengan mode aktif (ISU-017: dukung layar 90/120 Hz).
    private fun requestHighRefreshRate() {
        runCatching {
            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val currentMode = activeDisplay.mode ?: return
            val bestMode = activeDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return
            if (bestMode.modeId != currentMode.modeId ||
                window.attributes.preferredDisplayModeId != bestMode.modeId ||
                window.attributes.preferredRefreshRate != bestMode.refreshRate
            ) {
                window.attributes = window.attributes.apply {
                    preferredDisplayModeId = bestMode.modeId
                    preferredRefreshRate = bestMode.refreshRate
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/volume_keys")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIntercept" -> {
                        interceptVolumeKeys = call.arguments as? Boolean ?: false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/system_settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAutoRotateEnabled" -> {
                        val enabled = runCatching {
                            Settings.System.getInt(
                                contentResolver,
                                Settings.System.ACCELEROMETER_ROTATION,
                                0,
                            ) == 1
                        }.getOrDefault(false)
                        result.success(enabled)
                    }
                    "setKeepScreenOn" -> {
                        val enabled = call.arguments as? Boolean ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/physical_orientation")
            .setStreamHandler(object : EventChannel.StreamHandler {
                private var listener: OrientationEventListener? = null
                private var lastSent: String? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    lastSent = null
                    val l = object : OrientationEventListener(this@MainActivity) {
                        override fun onOrientationChanged(orientation: Int) {
                            if (orientation == ORIENTATION_UNKNOWN) return
                            // Histeresis ±30° agar tidak berkedip di sudut miring tanggung.
                            val next = when {
                                orientation <= 30 || orientation >= 330 || orientation in 150..210 -> "portrait"
                                orientation in 60..120 || orientation in 240..300 -> "landscape"
                                else -> null
                            }
                            if (next != null && next != lastSent) {
                                lastSent = next
                                events?.success(next)
                            }
                        }
                    }
                    if (l.canDetectOrientation()) {
                        l.enable()
                        listener = l
                    }
                }

                override fun onCancel(arguments: Any?) {
                    listener?.disable()
                    listener = null
                    lastSent = null
                }
            })
        val mediaEdit = MediaEditHandler(this)
        mediaEditHandler = mediaEdit
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_edit")
            .setMethodCallHandler(mediaEdit)
        val mediaTrash = MediaTrashHandler(this)
        mediaTrashHandler = mediaTrash
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_trash")
            .setMethodCallHandler(mediaTrash)
        val mediaFolder = MediaFolderHandler(this)
        mediaFolderHandler = mediaFolder
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_folder")
            .setMethodCallHandler(mediaFolder)
        val backupSaf = BackupSafHandler(this)
        backupSafHandler = backupSaf
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/backup_saf")
            .setMethodCallHandler(backupSaf)
        val subtitlePicker = SubtitlePickerHandler(this)
        subtitlePickerHandler = subtitlePicker
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/subtitle_picker")
            .setMethodCallHandler(subtitlePicker)
        val audioPicker = AudioPickerHandler(this)
        audioPickerHandler = audioPicker
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/audio_picker")
            .setMethodCallHandler(audioPicker)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_share")
            .setMethodCallHandler(MediaShareHandler(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/collage")
            .setMethodCallHandler(CollageRenderer(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/clip_cutter")
            .setMethodCallHandler(ClipCutterHandler(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/photo_render")
            .setMethodCallHandler(PhotoRenderHandler(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/vault_security")
            .setMethodCallHandler(VaultSecurityHandler(this))
        val mediaPlayback = MediaPlaybackHandler(this)
        mediaPlaybackHandler = mediaPlayback
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_playback")
            .setMethodCallHandler(mediaPlayback)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/media_playback/events")
            .setStreamHandler(mediaPlayback)
        val pip = PipHandler(this)
        pipHandler = pip
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/pip")
            .setMethodCallHandler(pip)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/pip/events")
            .setStreamHandler(pip)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/ctd")
            .setMethodCallHandler(CtdHandler(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/print")
            .setMethodCallHandler(MediaPrintHandler(this))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galliera/studio_export")
            .setMethodCallHandler(StudioExportHandler(this))
    }

    private var mediaEditHandler: MediaEditHandler? = null
    private var mediaTrashHandler: MediaTrashHandler? = null
    private var mediaFolderHandler: MediaFolderHandler? = null
    private var backupSafHandler: BackupSafHandler? = null
    private var subtitlePickerHandler: SubtitlePickerHandler? = null
    private var audioPickerHandler: AudioPickerHandler? = null
    private var mediaPlaybackHandler: MediaPlaybackHandler? = null
    private var pipHandler: PipHandler? = null

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipHandler?.onPictureInPictureModeChanged(isInPictureInPictureMode)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        pipHandler?.onUserLeaveHint()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (mediaPlaybackHandler?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        pipHandler?.dispose()
        pipHandler = null
        mediaPlaybackHandler?.dispose()
        mediaPlaybackHandler = null
        super.onDestroy()
    }

    @Deprecated("Diteruskan ke FlutterActivity; dipakai untuk dialog izin MediaStore.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (mediaEditHandler?.onActivityResult(requestCode, resultCode) == true) return
        if (mediaTrashHandler?.onActivityResult(requestCode, resultCode) == true) return
        if (mediaFolderHandler?.onActivityResult(requestCode, resultCode) == true) return
        if (backupSafHandler?.onActivityResult(requestCode, resultCode, data) == true) return
        if (subtitlePickerHandler?.onActivityResult(requestCode, resultCode, data) == true) return
        if (audioPickerHandler?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    // dispatchKeyEvent dipanggil paling awal (sebelum Flutter memproses
    // tombol), jadi pencegatan tidak bergantung pada alur key event Flutter.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val keyCode = event.keyCode
        if (interceptVolumeKeys &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            // Tahan tombol = event berulang (repeatCount > 0) → ikut naik/turun.
            if (event.action == KeyEvent.ACTION_DOWN) {
                val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                audio.adjustStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) AudioManager.ADJUST_RAISE
                    else AudioManager.ADJUST_LOWER,
                    0, // tanpa FLAG_SHOW_UI → panel sistem tidak muncul
                )
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}
