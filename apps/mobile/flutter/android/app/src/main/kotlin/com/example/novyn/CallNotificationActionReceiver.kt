package com.example.novyn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Routes actions from the ongoing-call notification back to the active
 * Flutter call screen. The foreground service never owns WebRTC state.
 */
class CallNotificationActionReceiver : BroadcastReceiver() {
    companion object {
        const val EXTRA_ACTION_ID = "callNotificationActionId"
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val actionId = intent?.getStringExtra(EXTRA_ACTION_ID)
            ?.takeIf { it in setOf("call_toggle_mute", "call_toggle_speaker", "call_end") }
            ?: return

        val activityIntent = Intent(context, MainActivity::class.java).apply {
            action = MainActivity.ACTION_CALL_NOTIFICATION_ACTION
            putExtra(MainActivity.EXTRA_CALL_NOTIFICATION_ACTION, actionId)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            )
        }
        try {
            context.startActivity(activityIntent)
        } catch (error: Exception) {
            android.util.Log.e("NovynCallAction", "Could not route call action to Novyn", error)
        }
    }
}
