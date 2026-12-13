package com.iptv.iptv_flutter

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

// Use the same engine and secure-storage writer as the foreground activity.
// If the OS evicts it, startup reconciliation handles outstanding changes.
class DriveSyncJob : JobService() {
    companion object {
        private const val ID = 49219
        private var channel = WeakReference<MethodChannel>(null)
        fun schedule(context: Context, bridge: MethodChannel, enabled: Boolean) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (!enabled) {
                scheduler.cancel(ID)
                channel.clear()
                return
            }
            channel = WeakReference(bridge)
            scheduler.schedule(JobInfo.Builder(ID, ComponentName(context, DriveSyncJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(30L * 60 * 1000).build())
        }
    }
    private var active: JobParameters? = null
    override fun onStartJob(params: JobParameters): Boolean {
        val bridge = channel.get()
        if (bridge == null) {
            getSystemService(JobScheduler::class.java).cancel(ID)
            return false
        }
        active = params
        bridge.invokeMethod("backgroundSync", null, object : MethodChannel.Result {
            override fun success(result: Any?) = finish(params)
            override fun error(code: String, message: String?, details: Any?) = finish(params)
            override fun notImplemented() = finish(params)
        })
        return true
    }
    private fun finish(params: JobParameters) {
        if (active === params) {
            active = null
            jobFinished(params, false)
        }
    }
    override fun onStopJob(params: JobParameters): Boolean {
        active = null
        return false
    }
}
