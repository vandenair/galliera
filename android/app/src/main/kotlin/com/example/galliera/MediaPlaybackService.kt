package com.example.galliera

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.io.File

/**
 * Foreground service ringan untuk **Background Play** (`F11c-core`) memakai
 * `MediaSession` & notifikasi `Notification.MediaStyle` bawaan Android SDK
 * (tanpa dependensi eksternal baru).
 */
class MediaPlaybackService : Service() {

    private var mediaSession: MediaSession? = null
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var noisyReceiverRegistered = false

    private var currentTitle = "Video"
    private var currentDurationMs = 0L
    private var currentPositionMs = 0L
    private var currentIsPlaying = false
    private var currentCanSkipPrev = false
    private var currentCanSkipNext = false
    private var currentThumbPath: String? = null
    private var currentThumbBitmap: Bitmap? = null

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
            -> {
                if (currentIsPlaying) {
                    emitEvent(mapOf("type" to "pause", "reason" to "audio_focus"))
                    currentIsPlaying = false
                    updateSessionAndNotification()
                }
            }
        }
    }

    private val becomingNoisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                emitEvent(mapOf("type" to "pause", "reason" to "noisy"))
                currentIsPlaying = false
                updateSessionAndNotification()
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createNotificationChannel()
        initMediaSession()
        registerNoisyReceiver()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START_OR_UPDATE -> {
                currentTitle = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "Video"
                currentDurationMs = intent.getLongExtra(EXTRA_DURATION_MS, 0L).coerceAtLeast(0L)
                currentPositionMs = intent.getLongExtra(EXTRA_POSITION_MS, 0L).coerceAtLeast(0L)
                currentIsPlaying = intent.getBooleanExtra(EXTRA_IS_PLAYING, false)
                currentCanSkipPrev = intent.getBooleanExtra(EXTRA_CAN_SKIP_PREV, false)
                currentCanSkipNext = intent.getBooleanExtra(EXTRA_CAN_SKIP_NEXT, false)

                val thumbPath = intent.getStringExtra(EXTRA_THUMB_PATH)?.takeIf { it.isNotBlank() }
                if (thumbPath != currentThumbPath) {
                    currentThumbPath = thumbPath
                    currentThumbBitmap = loadSafeThumb(thumbPath)
                }

                if (currentIsPlaying) {
                    requestAudioFocus()
                }
                startInForeground(buildNotification())
                updateSessionStateAndMetadata()
            }
            ACTION_TOGGLE_PLAY_PAUSE -> {
                emitEvent(mapOf("type" to "toggle_play_pause"))
            }
            ACTION_SEEK_BACK -> {
                emitEvent(mapOf("type" to "seek_by", "deltaMs" to -10_000L))
            }
            ACTION_SEEK_FORWARD -> {
                emitEvent(mapOf("type" to "seek_by", "deltaMs" to 10_000L))
            }
            ACTION_SKIP_PREV -> {
                emitEvent(mapOf("type" to "skip_previous"))
            }
            ACTION_SKIP_NEXT -> {
                emitEvent(mapOf("type" to "skip_next"))
            }
            ACTION_STOP -> {
                emitEvent(mapOf("type" to "stop"))
                stopPlaybackService()
            }
            null -> {
                stopPlaybackService()
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        emitEvent(mapOf("type" to "stop"))
        stopPlaybackService()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        abandonAudioFocus()
        unregisterNoisyReceiver()
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        currentThumbBitmap?.recycle()
        currentThumbBitmap = null
        super.onDestroy()
    }

    private fun initMediaSession() {
        val session = MediaSession(this, "galliera_media_session")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                requestAudioFocus()
                emitEvent(mapOf("type" to "play"))
            }

            override fun onPause() {
                emitEvent(mapOf("type" to "pause", "reason" to "media_session"))
            }

            override fun onRewind() {
                emitEvent(mapOf("type" to "seek_by", "deltaMs" to -10_000L))
            }

            override fun onFastForward() {
                emitEvent(mapOf("type" to "seek_by", "deltaMs" to 10_000L))
            }

            override fun onSkipToPrevious() {
                emitEvent(mapOf("type" to "skip_previous"))
            }

            override fun onSkipToNext() {
                emitEvent(mapOf("type" to "skip_next"))
            }

            override fun onSeekTo(pos: Long) {
                emitEvent(mapOf("type" to "seek_to", "positionMs" to pos.coerceAtLeast(0L)))
            }

            override fun onStop() {
                emitEvent(mapOf("type" to "stop"))
                stopPlaybackService()
            }
        })
        session.isActive = true
        mediaSession = session
    }

    private fun updateSessionAndNotification() {
        updateSessionStateAndMetadata()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        runCatching { nm.notify(NOTIFICATION_ID, buildNotification()) }
    }

    private fun updateSessionStateAndMetadata() {
        val session = mediaSession ?: return
        val metadataBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, currentTitle)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, currentDurationMs)
        currentThumbBitmap?.let { bmp ->
            if (!bmp.isRecycled) {
                metadataBuilder.putBitmap(MediaMetadata.METADATA_KEY_ART, bmp)
                metadataBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bmp)
            }
        }
        session.setMetadata(metadataBuilder.build())

        var actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_REWIND or
            PlaybackState.ACTION_FAST_FORWARD or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_STOP
        if (currentCanSkipPrev) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        if (currentCanSkipNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT

        val stateCode = if (currentIsPlaying) {
            PlaybackState.STATE_PLAYING
        } else {
            PlaybackState.STATE_PAUSED
        }
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, currentPositionMs, if (currentIsPlaying) 1.0f else 0.0f)
            .build()
        session.setPlaybackState(state)
    }

    private fun startInForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val contentIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPending = PendingIntent.getActivity(
            this,
            0,
            contentIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val prevAction = if (currentCanSkipPrev) {
            Notification.Action.Builder(
                android.R.drawable.ic_media_previous,
                "Sebelumnya",
                servicePendingIntent(ACTION_SKIP_PREV, 1),
            ).build()
        } else {
            Notification.Action.Builder(
                android.R.drawable.ic_media_rew,
                "Mundur 10 detik",
                servicePendingIntent(ACTION_SEEK_BACK, 2),
            ).build()
        }

        val toggleAction = Notification.Action.Builder(
            if (currentIsPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            if (currentIsPlaying) "Jeda" else "Putar",
            servicePendingIntent(ACTION_TOGGLE_PLAY_PAUSE, 3),
        ).build()

        val nextAction = if (currentCanSkipNext) {
            Notification.Action.Builder(
                android.R.drawable.ic_media_next,
                "Berikutnya",
                servicePendingIntent(ACTION_SKIP_NEXT, 4),
            ).build()
        } else {
            Notification.Action.Builder(
                android.R.drawable.ic_media_ff,
                "Maju 10 detik",
                servicePendingIntent(ACTION_SEEK_FORWARD, 5),
            ).build()
        }

        val closeAction = Notification.Action.Builder(
            android.R.drawable.ic_menu_close_clear_cancel,
            "Tutup",
            servicePendingIntent(ACTION_STOP, 6),
        ).build()

        val mediaStyle = Notification.MediaStyle()
            .setShowActionsInCompactView(0, 1, 2)
        mediaSession?.sessionToken?.let { mediaStyle.setMediaSession(it) }

        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(currentTitle)
            .setContentText(if (currentIsPlaying) "Memutar di latar belakang" else "Dijeda")
            .setContentIntent(contentPending)
            .setOngoing(currentIsPlaying)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setStyle(mediaStyle)
            .addAction(prevAction)
            .addAction(toggleAction)
            .addAction(nextAction)
            .addAction(closeAction)

        currentThumbBitmap?.let { bmp ->
            if (!bmp.isRecycled) builder.setLargeIcon(bmp)
        }
        return builder.build()
    }

    private fun servicePendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, MediaPlaybackService::class.java).apply {
            this.action = action
        }
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Pemutaran Media",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Kontrol pemutaran video di latar belakang"
                setShowBadge(false)
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun requestAudioFocus() {
        val am = audioManager ?: return
        if (hasAudioFocus) return
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = audioFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                .setOnAudioFocusChangeListener(audioFocusListener)
                .build()
                .also { audioFocusRequest = it }
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(
                audioFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            )
        }
        hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonAudioFocus() {
        val am = audioManager ?: return
        if (!hasAudioFocus) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(audioFocusListener)
        }
        hasAudioFocus = false
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(becomingNoisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(becomingNoisyReceiver, filter)
            }
            noisyReceiverRegistered = true
        }.onFailure { Log.w(TAG, "Gagal mendaftarkan receiver audio noisy", it) }
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        runCatching { unregisterReceiver(becomingNoisyReceiver) }
        noisyReceiverRegistered = false
    }

    private fun loadSafeThumb(path: String?): Bitmap? {
        if (path.isNullOrEmpty()) return null
        return runCatching {
            val file = File(path)
            if (!file.exists() || !file.canRead()) return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            val maxSide = maxOf(bounds.outWidth, bounds.outHeight)
            if (maxSide <= 0) return null
            var sample = 1
            while (maxSide / (sample * 2) >= 256) {
                sample *= 2
            }
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        }.getOrNull()
    }

    private fun stopPlaybackService() {
        abandonAudioFocus()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun emitEvent(event: Map<String, Any?>) {
        eventDispatcher?.invoke(event)
    }

    companion object {
        private const val TAG = "MediaPlaybackService"
        private const val CHANNEL_ID = "galliera_media_playback"
        private const val NOTIFICATION_ID = 0x6A20

        const val ACTION_START_OR_UPDATE = "com.example.galliera.action.START_OR_UPDATE"
        const val ACTION_TOGGLE_PLAY_PAUSE = "com.example.galliera.action.TOGGLE_PLAY_PAUSE"
        const val ACTION_SEEK_BACK = "com.example.galliera.action.SEEK_BACK"
        const val ACTION_SEEK_FORWARD = "com.example.galliera.action.SEEK_FORWARD"
        const val ACTION_SKIP_PREV = "com.example.galliera.action.SKIP_PREV"
        const val ACTION_SKIP_NEXT = "com.example.galliera.action.SKIP_NEXT"
        const val ACTION_STOP = "com.example.galliera.action.STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_DURATION_MS = "durationMs"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_IS_PLAYING = "isPlaying"
        const val EXTRA_CAN_SKIP_PREV = "canSkipPrev"
        const val EXTRA_CAN_SKIP_NEXT = "canSkipNext"
        const val EXTRA_THUMB_PATH = "thumbPath"

        @Volatile
        var eventDispatcher: ((Map<String, Any?>) -> Unit)? = null
    }
}
