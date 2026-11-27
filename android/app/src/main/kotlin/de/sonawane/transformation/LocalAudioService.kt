package de.sonawane.transformation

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
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.MediaPlayer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

internal class LocalAudioService : Service() {
    private data class Track(val id: String, val title: String, val uri: Uri)

    private val handler = Handler(Looper.getMainLooper())
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private lateinit var session: MediaSession
    private lateinit var focusRequest: AudioFocusRequest
    private lateinit var manager: AudioManager
    private var focusHeld = false
    private var track: Track? = null
    private var player: MediaPlayer? = null
    private var loading = false
    private var ready = false
    private var seeking: Int? = null
    private var playWhenReady = false
    private var completed = false
    private var error: String? = null
    private var position = 0
    private var length: Int? = null

    private val checkpoint = object : Runnable {
        override fun run() {
            remember()
            if (playing()) handler.postDelayed(this, 5000)
        }
    }

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) pausePlayback()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        live = this
        manager = getSystemService(AudioManager::class.java)
        focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes)
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener({ change ->
                if (change < 0) pausePlayback()
            }, handler)
            .build()
        val channel = NotificationChannel(CHANNEL, "Audio playback", NotificationManager.IMPORTANCE_LOW)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        session = MediaSession(this, "TransformationAudio").apply {
            setSessionActivity(openApp())
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = resumePlayback()
                override fun onPause() = pausePlayback()
                override fun onStop() = stopPlayback()
                override fun onSeekTo(pos: Long) = seek(pos.coerceIn(0, Int.MAX_VALUE.toLong()).toInt())
            }, handler)
        }
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(noisy, filter, RECEIVER_NOT_EXPORTED)
        else @Suppress("DEPRECATION") registerReceiver(noisy, filter)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            OPEN -> {
                val id = intent.getStringExtra("id")
                val title = intent.getStringExtra("title")
                val uri = intent.data
                if (id == null || title == null || uri == null || uri.scheme != "content") stopSelf()
                else open(Track(id, title, uri))
            }
            PLAY -> resumePlayback()
            PAUSE -> pausePlayback()
            STOP -> stopPlayback()
            else -> stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun open(selected: Track) {
        if (track == selected && (ready || loading)) {
            resumePlayback()
            return
        }
        remember()
        releasePlayer()
        track = selected
        val saved = progress(this)
        position = saved.getInt("position.${selected.id}", 0)
        length = saved.getInt("length.${selected.id}", 0).takeIf { it > 0 }
        completed = false
        error = null
        loading = true
        playWhenReady = true
        remember()
        publish(foreground = true)
        try {
            val media = MediaPlayer()
            player = media
            media.setAudioAttributes(attributes)
            media.setWakeMode(this, PowerManager.PARTIAL_WAKE_LOCK)
            media.setOnPreparedListener { prepared ->
                if (player !== prepared) return@setOnPreparedListener
                ready = true
                length = prepared.duration.takeIf { it > 0 }
                val offset = position
                if (offset > 0) seek(offset) else preparedToPlay()
            }
            media.setOnSeekCompleteListener { changed ->
                if (player !== changed) return@setOnSeekCompleteListener
                seeking = null
                if (loading) preparedToPlay() else publish(foreground = playing())
                remember()
            }
            media.setOnCompletionListener { finished ->
                if (player !== finished) return@setOnCompletionListener
                completed = true
                position = 0
                playWhenReady = false
                remember()
                abandonFocus()
                publish(foreground = false)
            }
            media.setOnErrorListener { failed, _, _ ->
                if (player === failed) fail("format")
                true
            }
            media.setDataSource(this, selected.uri)
            media.prepareAsync()
        } catch (_: Exception) {
            fail("source")
        }
    }

    private fun preparedToPlay() {
        loading = false
        if (playWhenReady) resumePlayback() else publish(foreground = false)
    }

    private fun resumePlayback() {
        if (track == null || error != null) return
        playWhenReady = true
        publish(foreground = true)
        if (loading || !ready) return
        if (playing()) return
        try {
            if (!focusHeld) {
                focusHeld = manager.requestAudioFocus(focusRequest) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
            if (!focusHeld) {
                fail("focus")
                return
            }
            if (completed) {
                completed = false
                player?.seekTo(0L, MediaPlayer.SEEK_CLOSEST_SYNC)
            }
            player?.start()
            remember()
            publish(foreground = true)
            handler.removeCallbacks(checkpoint)
            handler.postDelayed(checkpoint, 5000)
        } catch (_: Exception) {
            fail("source")
        }
    }

    fun pausePlayback() {
        if (track == null) return
        playWhenReady = false
        if (playing()) player?.pause()
        remember()
        abandonFocus()
        publish(foreground = loading)
    }

    fun seek(target: Int) {
        if (!ready) return
        val duration = length ?: run { if (loading) preparedToPlay(); return }
        val requested = target.coerceIn(0, (duration - 1).coerceAtLeast(0))
        try {
            completed = false
            seeking = requested
            player?.seekTo(requested.toLong(), MediaPlayer.SEEK_CLOSEST)
        } catch (_: Exception) {
            fail("source")
        }
    }

    private fun fail(code: String) {
        remember()
        releasePlayer()
        playWhenReady = false
        error = code
        publish(foreground = false)
    }

    private fun stopPlayback() {
        remember()
        releasePlayer()
        stopForeground(STOP_FOREGROUND_REMOVE)
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION)
        stopSelf()
    }

    private fun releasePlayer() {
        abandonFocus()
        player?.release()
        player = null
        loading = false
        ready = false
        seeking = null
    }

    private fun abandonFocus() {
        handler.removeCallbacks(checkpoint)
        if (focusHeld) manager.abandonAudioFocusRequest(focusRequest)
        focusHeld = false
    }

    private fun playing() = ready && runCatching { player?.isPlaying == true }.getOrDefault(false)

    private fun currentPosition(): Int = when {
        completed -> 0
        seeking != null -> seeking!!
        ready -> runCatching { player?.currentPosition ?: position }.getOrDefault(position)
        else -> position
    }

    private fun remember() {
        val current = track ?: return
        position = currentPosition()
        progress(this).edit().putString("track", current.id)
            .putInt("position.${current.id}", position)
            .putInt("length.${current.id}", length ?: 0)
            .putBoolean("completed.${current.id}", completed)
            .apply()
    }

    private fun publish(foreground: Boolean) {
        val current = track ?: return
        val playing = playing()
        val state = when {
            error != null -> PlaybackState.STATE_ERROR
            loading -> PlaybackState.STATE_BUFFERING
            completed -> PlaybackState.STATE_STOPPED
            playing -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        session.setMetadata(MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_MEDIA_ID, current.id)
            .putString(MediaMetadata.METADATA_KEY_TITLE, current.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, "Ashtavakra Maha Geeta")
            .putLong(MediaMetadata.METADATA_KEY_DURATION, (length ?: -1).toLong())
            .build())
        session.setPlaybackState(PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP or PlaybackState.ACTION_SEEK_TO)
            .setState(state, currentPosition().toLong(), if (playing) 1f else 0f)
            .build())
        session.isActive = error == null
        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(current.title)
            .setContentText("Ashtavakra Maha Geeta")
            .setContentIntent(openApp())
            .setOnlyAlertOnce(true)
            .setOngoing(foreground)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0))
        if (playing || loading) builder.addAction(mediaAction(android.R.drawable.ic_media_pause, "Pause", PAUSE))
        else builder.addAction(mediaAction(android.R.drawable.ic_media_play, "Play", PLAY))
        builder.addAction(mediaAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop", STOP))
        val notification = builder.build()
        if (foreground) {
            if (Build.VERSION.SDK_INT >= 29) startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            else startForeground(NOTIFICATION, notification)
        } else if (error != null) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            getSystemService(NotificationManager::class.java).cancel(NOTIFICATION)
        } else {
            stopForeground(STOP_FOREGROUND_DETACH)
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification)
        }
    }

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE
    )

    private fun mediaAction(icon: Int, title: String, command: String): Notification.Action =
        Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(this, icon), title,
            PendingIntent.getService(this, 0, Intent(this, LocalAudioService::class.java).setAction(command), PendingIntent.FLAG_IMMUTABLE)
        ).build()

    override fun onTaskRemoved(rootIntent: Intent?) {
        remember()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        remember()
        releasePlayer()
        unregisterReceiver(noisy)
        session.release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION)
        live = null
        super.onDestroy()
    }

    companion object {
        const val OPEN = "transformation.audio.OPEN"
        private const val PLAY = "transformation.audio.PLAY"
        private const val PAUSE = "transformation.audio.PAUSE"
        private const val STOP = "transformation.audio.STOP"
        private const val CHANNEL = "transformation_audio"
        private const val NOTIFICATION = 523
        var live: LocalAudioService? = null
            private set

        private fun progress(context: Context) = context.getSharedPreferences("audio_positions", Context.MODE_PRIVATE)

        fun playback(context: Context): Map<String, Any?> {
            val running = live
            val saved = progress(context)
            val id = running?.track?.id ?: saved.getString("track", null)
            return mapOf(
                "trackId" to id,
                "positionMs" to (running?.currentPosition() ?: saved.getInt("position.$id", 0)),
                "durationMs" to (running?.length ?: saved.getInt("length.$id", 0).takeIf { it > 0 }),
                "playing" to (running?.playing() == true),
                "loading" to (running?.loading == true),
                "completed" to (running?.completed ?: saved.getBoolean("completed.$id", false)),
                "seekable" to (running?.ready == true && running.length != null),
                "error" to running?.error,
            )
        }
    }
}
