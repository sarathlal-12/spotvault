package com.spotvault.widgets;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;
import org.json.JSONObject;

/** 2. Player, medium: like, previous, play, next. */
public class PlayerWidget extends AppWidgetProvider {
    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) update(context, manager, id);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id, Bundle options) {
        update(context, manager, id);
    }

    static void updateAll(Context context) {
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        if (manager == null) return;
        for (int id : manager.getAppWidgetIds(new ComponentName(context, PlayerWidget.class))) update(context, manager, id);
    }

    private static void update(Context context, AppWidgetManager manager, int id) {
        Bundle o = manager.getAppWidgetOptions(id);
        // The size in portrait: smallest width, largest height.
        int width = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), height = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
        manager.updateAppWidget(id, views(context, width > 0 ? width : 320, height > 0 ? height : 150));
    }

    static RemoteViews views(Context context, int widthDp, int heightDp) {
        RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.widget_player);
        JSONObject s = WidgetData.read(context);
        v.setOnClickPendingIntent(android.R.id.background, open(context, "player"));
        boolean any = !s.optString("title").isEmpty();
        v.setViewVisibility(R.id.song, any ? View.VISIBLE : View.GONE);
        v.setViewVisibility(R.id.empty, any ? View.GONE : View.VISIBLE);
        if (!any) return v;

        float dp = context.getResources().getDisplayMetrics().density;
        String path = s.optString("cover");
        // A soft picture needs few pixels; widgets may only hold small ones.
        float k = Math.min(1f, 400f / Math.max(widthDp, heightDp));
        Bitmap glow = WidgetData.glow(path, Math.max(1, Math.round(widthDp * k)), Math.max(1, Math.round(heightDp * k)), 24 * k);
        v.setImageViewBitmap(R.id.glow, glow);
        Bitmap cover = WidgetData.cover(path, Math.round(52 * Math.min(dp, 3f)));
        if (cover != null) v.setImageViewBitmap(R.id.cover, cover);
        else v.setImageViewResource(R.id.cover, R.drawable.widget_note);

        v.setTextViewText(R.id.title, s.optString("title"));
        v.setTextViewText(R.id.artist, s.optString("artist"));

        double length = s.optDouble("len", 0), position = s.optDouble("pos", 0);
        boolean playing = s.optBoolean("playing");
        if (playing) position += (System.currentTimeMillis() - s.optDouble("at", 0)) * s.optDouble("speed", 1);
        // Past the end without news: the app was closed.
        if (length > 0 && position > length + 5000) playing = false;
        v.setProgressBar(R.id.progress, 1000, length > 0 ? (int) Math.max(0, Math.min(1000, position / length * 1000)) : 0, false);

        boolean liked = s.optBoolean("liked");
        v.setViewVisibility(R.id.like_box, s.optBoolean("canLike") ? View.VISIBLE : View.GONE);
        v.setImageViewResource(R.id.like, liked ? R.drawable.widget_heart_full : R.drawable.widget_heart);
        v.setContentDescription(R.id.like, context.getString(liked ? R.string.widget_unlike : R.string.widget_like));
        v.setImageViewResource(R.id.toggle, playing ? R.drawable.widget_pause : R.drawable.widget_play);
        v.setContentDescription(R.id.toggle, context.getString(playing ? R.string.widget_pause : R.string.widget_play));
        v.setOnClickPendingIntent(R.id.like, press(context, "like"));
        v.setOnClickPendingIntent(R.id.previous, press(context, "previous"));
        v.setOnClickPendingIntent(R.id.toggle, press(context, "toggle"));
        v.setOnClickPendingIntent(R.id.next, press(context, "next"));
        return v;
    }

    private static PendingIntent press(Context context, String action) {
        Intent i = new Intent(context, WidgetAction.class).setAction(action).addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
        return PendingIntent.getBroadcast(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    static PendingIntent open(Context context, String page) {
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse("spotvault://open/" + page)).setPackage(context.getPackageName()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return PendingIntent.getActivity(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
}
