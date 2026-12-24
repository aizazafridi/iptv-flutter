package com.iptv.iptv_flutter

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaCodecList
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multiViewChannel: MethodChannel? = null
    private var radioChannel: MethodChannel? = null
    private var radioPlayer: MediaPlayer? = null
    private var radioPrepared = false
    private var radioFocusRequest: AudioFocusRequest? = null
    private var focusRequest: AudioFocusRequest? = null
    private var ownsFocus = false
    private val audioManager by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        runOnUiThread { multiViewChannel?.invokeMethod("audioFocus", change == AudioManager.AUDIOFOCUS_GAIN) }
    }
    private val radioFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        runOnUiThread {
            if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                radioPlayer?.takeIf { it.isPlaying }?.pause()
                radioChannel?.invokeMethod("playing", false)
            }
        }
    }
    private var driveAuthorization: DriveAuthorization? = null
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (driveAuthorization?.handle(requestCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streamora/touch").setMethodCallHandler { call, result ->
            when (call.method) {
                "canPip" -> result.success(Build.VERSION.SDK_INT >= 26 &&
                    packageManager.hasSystemFeature("android.software.picture_in_picture"))
                "pip" -> result.success(Build.VERSION.SDK_INT >= 26 && runCatching {
                    enterPictureInPictureMode(android.app.PictureInPictureParams.Builder().build())
                }.getOrDefault(false))
                "brightness" -> {
                    val attrs = window.attributes
                    attrs.screenBrightness = (call.arguments as Number).toFloat()
                    window.attributes = attrs
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streamora/artwork")
            .setMethodCallHandler { call, result ->
                if (call.method == "limitedMemory") {
                    val manager = getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
                    result.success(manager.isLowRamDevice || manager.memoryClass <= 128)
                } else result.notImplemented()
            }
        driveAuthorization = DriveAuthorization(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streamora/recordings")
            .setMethodCallHandler { call, result ->
                if (call.method == "availableBytes") {
                    Thread {
                        val space = runCatching { filesDir.usableSpace }.getOrNull()
                        runOnUiThread { result.success(space) }
                    }.start()
                } else result.notImplemented()
            }
        multiViewChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streamora/multiview")
        multiViewChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "capabilities" -> Thread {
                    val decoders = mutableListOf<Map<String, Any>>()
                    try {
                        for (codec in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
                            if (codec.isEncoder) continue
                            if (Build.VERSION.SDK_INT >= 29 && !codec.isHardwareAccelerated) continue
                            for (mime in codec.supportedTypes) {
                                if (mime != "video/avc" && mime != "video/hevc") continue
                                try {
                                    val instances = if (Build.VERSION.SDK_INT >= 23)
                                        codec.getCapabilitiesForType(mime).maxSupportedInstances else 1
                                    decoders.add(mapOf("codec" to codec.name, "mime" to mime, "instances" to instances))
                                } catch (_: Exception) { }
                            }
                        }
                    } catch (_: Exception) { }
                    runOnUiThread { result.success(mapOf("decoders" to decoders)) }
                }.start()
                "requestAudioFocus" -> result.success(requestMultiViewFocus())
                "abandonAudioFocus" -> { abandonMultiViewFocus(); result.success(null) }
                else -> result.notImplemented()
            }
        }
        radioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streamora/radio")
        radioChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) result.error("invalid_url", "Missing radio stream URL.", null)
                    else openRadio(url, result)
                }
                "play" -> {
                    try {
                        if (radioPrepared) {
                            requestRadioFocus()
                            radioPlayer?.start()
                            radioChannel?.invokeMethod("playing", true)
                            result.success(null)
                        } else result.error("not_ready", "Radio stream is not ready.", null)
                    } catch (error: Exception) { result.error("play_failed", error.message, null) }
                }
                "pause" -> {
                    try {
                        radioPlayer?.takeIf { it.isPlaying }?.pause()
                        radioChannel?.invokeMethod("playing", false)
                        result.success(null)
                    } catch (error: Exception) { result.error("pause_failed", error.message, null) }
                }
                "stop" -> { releaseRadio(); result.success(null) }
                "dispose" -> { releaseRadio(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun openRadio(url: String, result: MethodChannel.Result) {
        releaseRadio()
        radioPrepared = false
        radioChannel?.invokeMethod("buffering", true)
        try {
            val player = MediaPlayer()
            radioPlayer = player
            player.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            player.setOnPreparedListener {
                if (radioPlayer !== it) return@setOnPreparedListener
                radioPrepared = true
                requestRadioFocus()
                it.start()
                radioChannel?.invokeMethod("buffering", false)
                radioChannel?.invokeMethod("playing", true)
            }
            player.setOnInfoListener { _, what, _ ->
                when (what) {
                    MediaPlayer.MEDIA_INFO_BUFFERING_START -> radioChannel?.invokeMethod("buffering", true)
                    MediaPlayer.MEDIA_INFO_BUFFERING_END -> radioChannel?.invokeMethod("buffering", false)
                }
                false
            }
            player.setOnErrorListener { _, what, extra ->
                radioPrepared = false
                radioChannel?.invokeMethod("playing", false)
                radioChannel?.invokeMethod("buffering", false)
                radioChannel?.invokeMethod("error", "Android MediaPlayer error $what/$extra")
                true
            }
            player.setOnCompletionListener {
                radioChannel?.invokeMethod("playing", false)
                radioChannel?.invokeMethod("error", "The radio stream ended.")
            }
            player.setDataSource(this, Uri.parse(url), mapOf(
                "User-Agent" to "Mozilla/5.0 (Linux; Android 9; Fire TV) Streamora/0.1",
                "Icy-MetaData" to "1"
            ))
            player.prepareAsync()
            result.success(null)
        } catch (error: Exception) {
            releaseRadio()
            result.error("open_failed", error.message ?: "Unable to open radio stream.", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun requestRadioFocus(): Boolean {
        val granted = if (Build.VERSION.SDK_INT >= 26) {
            val request = radioFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setOnAudioFocusChangeListener(radioFocusListener).build().also { radioFocusRequest = it }
            audioManager.requestAudioFocus(request)
        } else audioManager.requestAudioFocus(radioFocusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        return granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    @Suppress("DEPRECATION")
    private fun releaseRadio() {
        radioPrepared = false
        try { radioPlayer?.reset() } catch (_: Exception) { }
        try { radioPlayer?.release() } catch (_: Exception) { }
        radioPlayer = null
        if (Build.VERSION.SDK_INT >= 26) radioFocusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        else audioManager.abandonAudioFocus(radioFocusListener)
        radioChannel?.invokeMethod("playing", false)
        radioChannel?.invokeMethod("buffering", false)
    }
    @Suppress("DEPRECATION")
    private fun requestMultiViewFocus(): Boolean {
        val granted = if (Build.VERSION.SDK_INT >= 26) {
            val request = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setOnAudioFocusChangeListener(focusListener).build().also { focusRequest = it }
            audioManager.requestAudioFocus(request)
        } else audioManager.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        ownsFocus = granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return ownsFocus
    }
    @Suppress("DEPRECATION")
    private fun abandonMultiViewFocus() {
        if (!ownsFocus) return
        if (Build.VERSION.SDK_INT >= 26) focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        else audioManager.abandonAudioFocus(focusListener)
        ownsFocus = false
    }
    override fun onDestroy() {
        releaseRadio()
        radioChannel?.setMethodCallHandler(null)
        radioChannel = null
        abandonMultiViewFocus()
        multiViewChannel?.setMethodCallHandler(null)
        multiViewChannel = null
        super.onDestroy()
    }
}
