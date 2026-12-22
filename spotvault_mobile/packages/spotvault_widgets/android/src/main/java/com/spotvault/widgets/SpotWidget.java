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
import org.json.JSONArray;
import org.json.JSONObject;

/** What all widgets do the same way. */
abstract class SpotWidget extends AppWidgetProvider {
    private static final int[][] TOP = {
        {R.id.top1, R.id.top1_cover, R.id.top1_title, R.id.top1_plays},
        {R.id.top2, R.id.top2_cover, R.id.top2_title, R.id.top2_plays},
        {R.id.top3, R.id.top3_cover, R.id.top3_title, R.id.top3_plays},
    };

    static SpotWidget[] all() {
        return new SpotWidget[] {new PlayerWidget(), new ListeningWidget(), new EverythingWidget()};
    }

    /** The widget at this size, and the usual size in dp. */
    abstract RemoteViews views(Context context, int widthDp, int heightDp);

    abstract int usualHeight();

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
        for (SpotWidget w : all()) {
            for (int id : manager.getAppWidgetIds(new ComponentName(context, w.getClass()))) w.update(context, manager, id);
        }
    }

    private void update(Context context, AppWidgetManager manager, int id) {
        Bundle o = manager.getAppWidgetOptions(id);
        // The size in portrait: smallest width, largest height.
        int width = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), height = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
        manager.updateAppWidget(id, views(context, width > 0 ? width : 320, height > 0 ? height : usualHeight()));
    }

    // ---------------------------------------------------------------- parts
    static void glow(RemoteViews v, String cover, int widthDp, int heightDp) {
        // A soft picture needs few pixels; widgets may only hold small ones.
        float k = Math.min(1f, 400f / Math.max(widthDp, heightDp));
        v.setImageViewBitmap(R.id.glow, WidgetData.glow(cover, Math.max(1, Math.round(widthDp * k)), Math.max(1, Math.round(heightDp * k)), 24 * k));
    }

    private static int px(Context context, int dp) {
        return Math.round(dp * Math.min(context.getResources().getDisplayMetrics().density, 3f));
    }

    static void cover(Context context, RemoteViews v, int view, String path, int dp) {
        Bitmap b = WidgetData.cover(path, px(context, dp));
        if (b != null) v.setImageViewBitmap(view, b);
        else v.setImageViewResource(view, R.drawable.widget_note);
    }

    /** Cover, title, artist, progress and the play button. */
    static void song(Context context, RemoteViews v, JSONObject s) {
        cover(context, v, R.id.cover, s.optString("cover"), 52);
        v.setTextViewText(R.id.title, s.optString("title"));
        v.setTextViewText(R.id.artist, s.optString("artist"));
        double length = s.optDouble("len", 0), position = s.optDouble("pos", 0);
        boolean playing = s.optBoolean("playing");
        if (playing) position += (System.currentTimeMillis() - s.optDouble("at", 0)) * s.optDouble("speed", 1);
        // Past the end without news: the app was closed.
        if (length > 0 && position > length + 5000) playing = false;
        v.setProgressBar(R.id.progress, 1000, length > 0 ? (int) Math.max(0, Math.min(1000, position / length * 1000)) : 0, false);
        v.setImageViewResource(R.id.toggle, playing ? R.drawable.widget_pause : R.drawable.widget_play);
        v.setContentDescription(R.id.toggle, context.getString(playing ? R.string.widget_pause : R.string.widget_play));
        v.setOnClickPendingIntent(R.id.toggle, press(context, "toggle"));
        v.setOnClickPendingIntent(R.id.next, press(context, "next"));
    }

    /** The last seven days and the top three songs. */
    static void week(Context context, RemoteViews v, JSONObject s, boolean artist) {
        long[] week = WidgetData.week(s);
        v.setTextViewText(R.id.week_time, WidgetData.time(week));
        v.setImageViewBitmap(R.id.week_bars, WidgetData.bars(week, px(context, 130), px(context, 56)));
        JSONArray top = s.optJSONArray("top");
        int n = top == null ? 0 : top.length();
        v.setViewVisibility(R.id.top_empty, n == 0 ? View.VISIBLE : View.GONE);
        for (int i = 0; i < 3; i++) {
            JSONObject t = i < n ? top.optJSONObject(i) : null;
            v.setViewVisibility(TOP[i][0], t == null ? View.GONE : View.VISIBLE);
            if (t == null) continue;
            cover(context, v, TOP[i][1], t.optString("cover"), 34);
            v.setTextViewText(TOP[i][2], t.optString("title"));
            int count = t.optInt("plays");
            String plays = context.getResources().getQuantityString(R.plurals.widget_plays, count, count);
            v.setTextViewText(TOP[i][3], artist && !t.optString("artist").isEmpty() ? t.optString("artist") + " \u00B7 " + plays : plays);
        }
    }

    // ---------------------------------------------------------------- taps
    static PendingIntent press(Context context, String action) {
        Intent i = new Intent(context, WidgetAction.class).setAction(action).addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
        return PendingIntent.getBroadcast(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    static PendingIntent open(Context context, String page) {
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse("spotvault://open/" + page)).setPackage(context.getPackageName()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return PendingIntent.getActivity(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
}
