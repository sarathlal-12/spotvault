package com.spotvault.widgets;

import android.content.Context;
import android.widget.RemoteViews;
import org.json.JSONArray;
import org.json.JSONObject;

/** 4. Listening, medium: the last seven days and the top three songs. */
public class ListeningWidget extends SpotWidget {
    @Override
    int usualHeight() {
        return 150;
    }

    @Override
    RemoteViews views(Context context, int widthDp, int heightDp) {
        RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.widget_listening);
        JSONObject s = WidgetData.read(context);
        v.setOnClickPendingIntent(android.R.id.background, open(context, "listening"));
        JSONArray top = s.optJSONArray("top");
        JSONObject first = top == null ? null : top.optJSONObject(0);
        glow(v, first == null ? "" : first.optString("cover"), widthDp, heightDp);
        week(context, v, s, false);
        return v;
    }
}
