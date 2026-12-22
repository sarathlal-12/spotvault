package com.spotvault.widgets;

import android.content.Context;
import android.view.View;
import android.widget.RemoteViews;
import org.json.JSONObject;

/** 2. Player, medium: like, previous, play, next. */
public class PlayerWidget extends SpotWidget {
    @Override
    int usualHeight() {
        return 150;
    }

    @Override
    RemoteViews views(Context context, int widthDp, int heightDp) {
        RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.widget_player);
        JSONObject s = WidgetData.read(context);
        v.setOnClickPendingIntent(android.R.id.background, open(context, "player"));
        boolean any = !s.optString("title").isEmpty();
        v.setViewVisibility(R.id.song, any ? View.VISIBLE : View.GONE);
        v.setViewVisibility(R.id.empty, any ? View.GONE : View.VISIBLE);
        if (!any) return v;
        glow(v, s.optString("cover"), widthDp, heightDp);
        song(context, v, s);
        boolean liked = s.optBoolean("liked");
        v.setViewVisibility(R.id.like_box, s.optBoolean("canLike") ? View.VISIBLE : View.GONE);
        v.setImageViewResource(R.id.like, liked ? R.drawable.widget_heart_full : R.drawable.widget_heart);
        v.setContentDescription(R.id.like, context.getString(liked ? R.string.widget_unlike : R.string.widget_like));
        v.setOnClickPendingIntent(R.id.like, press(context, "like"));
        v.setOnClickPendingIntent(R.id.previous, press(context, "previous"));
        return v;
    }
}
