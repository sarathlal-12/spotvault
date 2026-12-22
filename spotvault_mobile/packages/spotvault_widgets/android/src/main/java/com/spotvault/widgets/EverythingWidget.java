package com.spotvault.widgets;

import android.content.Context;
import android.view.View;
import android.widget.RemoteViews;
import org.json.JSONObject;

/** 5. Everything, large: the player on top, the week below. */
public class EverythingWidget extends SpotWidget {
    @Override
    int usualHeight() {
        return 330;
    }

    @Override
    RemoteViews views(Context context, int widthDp, int heightDp) {
        RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.widget_everything);
        JSONObject s = WidgetData.read(context);
        v.setOnClickPendingIntent(android.R.id.background, open(context, "player"));
        v.setOnClickPendingIntent(R.id.week, open(context, "listening"));
        glow(v, s.optString("cover"), widthDp, heightDp);
        song(context, v, s);
        boolean any = !s.optString("title").isEmpty();
        if (!any) v.setTextViewText(R.id.title, context.getString(R.string.widget_empty));
        v.setViewVisibility(R.id.toggle, any ? View.VISIBLE : View.GONE);
        v.setViewVisibility(R.id.next, any ? View.VISIBLE : View.GONE);
        week(context, v, s, true);
        return v;
    }
}
