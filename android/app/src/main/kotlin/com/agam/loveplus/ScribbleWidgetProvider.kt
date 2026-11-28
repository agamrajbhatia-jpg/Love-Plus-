package com.agam.loveplus

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import java.io.File

class ScribbleWidgetProvider : HomeWidgetProvider() {

    private fun decodeDownsampledBitmap(path: String, maxDimension: Int = 1024): Bitmap? {
        return try {
            val boundsOptions = BitmapFactory.Options().apply {
                inJustDecodeBounds = true
            }
            BitmapFactory.decodeFile(path, boundsOptions)
            val width = boundsOptions.outWidth
            val height = boundsOptions.outHeight
            if (width <= 0 || height <= 0) return null

            var sampleSize = 1
            while ((width / sampleSize) > maxDimension || (height / sampleSize) > maxDimension) {
                sampleSize *= 2
            }

            val decodeOptions = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            BitmapFactory.decodeFile(path, decodeOptions)
        } catch (e: Exception) {
            Log.e("ScribbleWidgetProvider", "Failed to decode scribble bitmap at $path", e)
            null
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        try {
            val data = HomeWidgetPlugin.getData(context)

            appWidgetIds.forEach { widgetId ->
                try {
                    val views = RemoteViews(context.packageName, R.layout.scribble_widget_layout)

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
                                widgetId,
                                launchIntent,
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                            )
                        }
                        views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
                    } catch (e: Exception) {
                        Log.e("ScribbleWidgetProvider", "Failed to set PendingIntent on widget_root", e)
                    }

                    val scribblePath = data.getString("scribble_image_path", null)
                        ?: widgetData.getString("scribble_image_path", null)

                    val canvasColorHex = data.getString("scribble_canvas_color", null)
                        ?: widgetData.getString("scribble_canvas_color", null)
                        ?: data.getString("canvasColor", null)
                        ?: widgetData.getString("canvasColor", null)
                        ?: data.getString("bgColor", null)
                        ?: widgetData.getString("bgColor", null)

                    var parsedBgColor: Int? = null
                    if (!canvasColorHex.isNullOrBlank()) {
                        try {
                            parsedBgColor = android.graphics.Color.parseColor(canvasColorHex)
                        } catch (e: Exception) {
                            Log.e("ScribbleWidgetProvider", "Failed to parse canvas color: $canvasColorHex", e)
                        }
                    }

                    var loaded = false
                    if (!scribblePath.isNullOrBlank()) {
                        val file = File(scribblePath)
                        if (file.exists() && file.canRead() && file.length() > 0) {
                            val bitmap = decodeDownsampledBitmap(file.absolutePath, maxDimension = 1024)
                            if (bitmap != null) {
                                // Cache bust: clear old bitmap before setting newly decoded bitmap
                                views.setImageViewBitmap(R.id.iv_scribble_canvas, null)
                                views.setImageViewBitmap(R.id.iv_scribble_canvas, bitmap)
                                views.setViewVisibility(R.id.iv_scribble_canvas, View.VISIBLE)
                                views.setViewVisibility(R.id.ll_scribble_empty, View.GONE)
                                loaded = true
                            }
                        }
                    }

                    if (loaded) {
                        if (parsedBgColor != null) {
                            views.setInt(R.id.widget_root, "setBackgroundColor", parsedBgColor)
                            views.setViewVisibility(R.id.scribble_glow_flipper, View.GONE)
                        } else {
                            views.setInt(R.id.widget_root, "setBackgroundResource", R.drawable.bg_scribble_purple_glass)
                            views.setViewVisibility(R.id.scribble_glow_flipper, View.VISIBLE)
                        }
                    } else {
                        views.setImageViewBitmap(R.id.iv_scribble_canvas, null)
                        views.setViewVisibility(R.id.iv_scribble_canvas, View.GONE)
                        views.setViewVisibility(R.id.ll_scribble_empty, View.VISIBLE)
                        views.setInt(R.id.widget_root, "setBackgroundResource", R.drawable.bg_scribble_purple_glass)
                        views.setViewVisibility(R.id.scribble_glow_flipper, View.VISIBLE)
                    }

                    appWidgetManager.updateAppWidget(widgetId, views)
                } catch (e: Exception) {
                    Log.e("ScribbleWidgetProvider", "Error updating ScribbleWidget ($widgetId)", e)
                }
            }
        } catch (e: Exception) {
            Log.e("ScribbleWidgetProvider", "Error in ScribbleWidgetProvider onUpdate", e)
        }
    }
}


