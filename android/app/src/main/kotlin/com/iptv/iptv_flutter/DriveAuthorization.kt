package com.iptv.iptv_flutter

import android.app.Activity
import android.app.UiModeManager
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class DriveAuthorization(private val activity: Activity, messenger: BinaryMessenger) {
    private val client by lazy { Identity.getAuthorizationClient(activity) }
    private var pending: MethodChannel.Result? = null
    private val requestCode = 49218
    private val scope = "https://www.googleapis.com/auth/drive.appdata"
    private val bridge = MethodChannel(messenger, "streamora/drive")
    init {
        bridge.setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    DriveSyncJob.schedule(activity, bridge, call.arguments == true)
                    result.success(null)
                }
                "isTV" -> result.success(
                    activity.getSystemService(UiModeManager::class.java).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                        activity.packageManager.hasSystemFeature("android.software.leanback") ||
                        activity.packageManager.hasSystemFeature("android.hardware.type.television") ||
                        (Build.MANUFACTURER.equals("Amazon", true) && Build.MODEL.startsWith("AFT"))
                )
                "authorize" -> if (pending != null) result.error("busy", null, null) else {
                    pending = result
                    val interactive = call.argument<Boolean>("interactive") == true
                    val clear = call.argument<String>("clear")
                    try {
                        if (clear == null) authorize(interactive)
                        else client.clearToken(ClearTokenRequest.builder().setToken(clear).build())
                            .addOnSuccessListener { authorize(interactive) }
                            .addOnFailureListener { finish(null) }
                    } catch (_: Exception) { finish(null) }
                }
                else -> result.notImplemented()
            }
        }
    }
    private fun authorize(interactive: Boolean) {
        val builder = AuthorizationRequest.builder().setRequestedScopes(listOf(Scope(scope)))
        if (interactive) builder.setPrompt(AuthorizationRequest.Prompt.SELECT_ACCOUNT)
        client.authorize(builder.build()).addOnSuccessListener { response ->
            if (!response.hasResolution()) finish(response)
            else if (!interactive) finish(null)
            else try {
                activity.startIntentSenderForResult(response.pendingIntent!!.intentSender, requestCode, null, 0, 0, 0)
            } catch (_: Exception) { finish(null) }
        }.addOnFailureListener { finish(null) }
    }
    fun handle(code: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        try { finish(data?.let { client.getAuthorizationResultFromIntent(it) }) }
        catch (_: Exception) { finish(null) }
        return true
    }
    private fun finish(response: AuthorizationResult?) {
        val result = pending ?: return
        pending = null
        if (response != null && response.grantedScopes.contains(scope) && !response.accessToken.isNullOrBlank()) {
            result.success(response.accessToken)
        } else result.error("authorization", null, null)
    }
}
