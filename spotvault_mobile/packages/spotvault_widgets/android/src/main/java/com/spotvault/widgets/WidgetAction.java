package com.spotvault.widgets;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** A widget button. Goes to the player, which is started first if the app is closed. */
public class WidgetAction extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent.getAction() == null) return;
        PendingResult result = goAsync();
        WidgetsPlugin.press(context.getApplicationContext(), intent.getAction(), result::finish);
    }
}
