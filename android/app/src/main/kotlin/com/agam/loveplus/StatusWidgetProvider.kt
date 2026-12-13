package com.agam.loveplus

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

class StatusWidgetProvider : HomeWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        try {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            val componentName = android.content.ComponentName(context, StatusWidgetProvider::class.java)
            val appWidgetIds = appWidgetManager.getAppWidgetIds(componentName)
            if (appWidgetIds != null && appWidgetIds.isNotEmpty()) {
                val data = HomeWidgetPlugin.getData(context)
                onUpdate(context, appWidgetManager, appWidgetIds, data)
            }
        } catch (e: Exception) {
            Log.e("StatusWidgetProvider", "Error in onReceive forced update", e)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        val data = HomeWidgetPlugin.getData(context)
        appWidgetIds.forEach { appWidgetId ->
            try {
                val views = RemoteViews(context.packageName, R.layout.status_widget_layout)

                // Attach launch PendingIntent so tapping anywhere opens Love Plus
                try {
                    val pendingIntent = try {
                        HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
                    } catch (e: Exception) {
                        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                            ?: Intent(context, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                            }
                        PendingIntent.getActivity(
                            context,
                            appWidgetId,
                            launchIntent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )
                    }
                    views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
                } catch (e: Exception) {
                    Log.e("StatusWidgetProvider", "Failed to set PendingIntent on widget_root", e)
                }

                // Always show the direct native Rose-Glass layout for instantaneous 0ms updates
                views.setViewVisibility(R.id.widget_rendered_image, View.GONE)
                views.setViewVisibility(R.id.status_fallback_container, View.VISIBLE)

                // User 1 ("You")
                val user1Name = data.getString("user1_name", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: data.getString("my_name", null)?.takeIf { it.isNotBlank() }
                    ?: "You"

                val user1Initial = data.getString("user1_initial", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: user1Name.trim().firstOrNull()?.uppercaseChar()?.toString()
                    ?: "Y"

                val user1Status = data.getString("user1_status", null)
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() && it != "Waiting for sync..." }
                    ?: data.getString("my_status_text", null)
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() && it != "Waiting for sync..." }
                    ?: "Not updated"

                val user1Emoji = data.getString("user1_emoji", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: data.getString("my_status_emoji", null)?.takeIf { it.isNotBlank() }
                    ?: "💭"

                // User 2 ("Partner")
                val user2Name = data.getString("user2_name", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: data.getString("partner_name", null)?.takeIf { it.isNotBlank() }
                    ?: "Partner"

                val user2Initial = data.getString("user2_initial", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: user2Name.trim().firstOrNull()?.uppercaseChar()?.toString()
                    ?: "P"

                val user2Status = data.getString("user2_status", null)
                    ?.trim()
                    ?.takeIf { it.isNotEmpty() && it != "Waiting for sync..." }
                    ?: data.getString("partner_status_text", null)
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() && it != "Waiting for sync..." }
                    ?: "Not updated"

                val user2Emoji = data.getString("user2_emoji", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: data.getString("partner_status_emoji", null)?.takeIf { it.isNotBlank() }
                    ?: "✨"

                // Distance Pill
                val rawDistance = data.getString("distance_text", null)
                    ?.takeIf { it.isNotBlank() }
                    ?: data.getString("live_distance", null)?.takeIf { it.isNotBlank() }
                    ?: "📍 -- km apart"
                val distanceText = if (rawDistance.contains("📍")) {
                    rawDistance.replace("away", "apart")
                } else {
                    "📍 ${rawDistance.replace("away", "apart")}"
                }

                views.setTextViewText(R.id.tv_user1_name, user1Name)
                views.setTextViewText(R.id.tv_user1_initial, user1Initial)
                views.setTextViewText(R.id.tv_user1_status, user1Status)
                views.setTextViewText(R.id.tv_user1_emoji, user1Emoji)

                views.setTextViewText(R.id.tv_user2_name, user2Name)
                views.setTextViewText(R.id.tv_user2_initial, user2Initial)
                views.setTextViewText(R.id.tv_user2_status, user2Status)
                views.setTextViewText(R.id.tv_user2_emoji, user2Emoji)

                views.setTextViewText(R.id.tv_distance, distanceText)

                // Dynamic Fill Logic for Glass Heart Vessel (0% Empty, 50% Half, 100% Full)
                val hasUser1 = user1Status.isNotBlank() &&
                        user1Status != "Not updated" &&
                        user1Status != "No status"
                val hasUser2 = user2Status.isNotBlank() &&
                        user2Status != "Not updated" &&
                        user2Status != "No status"

                val (frame1Res, frame2Res, frame3Res) = when {
                    hasUser1 && hasUser2 -> Triple(
                        R.drawable.ic_glass_heart_full_1,
                        R.drawable.ic_glass_heart_full_2,
                        R.drawable.ic_glass_heart_full_3
                    )
                    hasUser1 || hasUser2 -> Triple(
                        R.drawable.ic_glass_heart_half_1,
                        R.drawable.ic_glass_heart_half_2,
                        R.drawable.ic_glass_heart_half_3
                    )
                    else -> Triple(
                        R.drawable.ic_glass_heart_empty,
                        R.drawable.ic_glass_heart_empty,
                        R.drawable.ic_glass_heart_empty
                    )
                }

                views.setImageViewResource(R.id.iv_heart_frame_1, frame1Res)
                views.setImageViewResource(R.id.iv_heart_frame_2, frame2Res)
                views.setImageViewResource(R.id.iv_heart_frame_3, frame3Res)

                appWidgetManager.updateAppWidget(appWidgetId, views)
            } catch (e: Exception) {
                Log.e("StatusWidgetProvider", "Error updating StatusWidget ($appWidgetId)", e)
            }
        }
    }
}
