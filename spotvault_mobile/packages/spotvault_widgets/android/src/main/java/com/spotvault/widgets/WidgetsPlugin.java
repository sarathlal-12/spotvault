package com.spotvault.widgets;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ApplicationInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;
import android.view.View;
import android.widget.FrameLayout;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Between the player (Dart, lib/home_widgets.dart) and the widgets. */
public class WidgetsPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final ExecutorService work = Executors.newSingleThreadExecutor();

    /** The player that said it is ready, and the buttons pressed before that. Main thread only. */
    private static WidgetsPlugin player;
    private static final List<Runnable> waiting = new ArrayList<>();

    private Context context;
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "spotvault/widgets");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        if (player == this) player = null;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "update":
                String json = (String) call.arguments;
                work.execute(() -> {
                    boolean ok = true;
                    try {
                        WidgetData.save(context, json);
                        SpotWidget.updateAll(context);
                    } catch (Exception e) {
                        Log.w("SpotVaultWidgets", "not updated", e);
                        ok = false;
                    }
                    boolean saved = ok;
                    main.post(() -> result.success(saved));
                });
                break;
            case "ready":
                player = this;
                List<Runnable> list = new ArrayList<>(waiting);
                waiting.clear();
                for (Runnable r : list) r.run();
                result.success(null);
                break;
            case "press":
                // For the test: the same way a widget button goes.
                press(context, (String) call.arguments, () -> result.success(null));
                break;
            case "draw":
                if ((context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) == 0) result.success(null);
                else result.success(draw((String) call.arguments));
                break;
            default:
                result.notImplemented();
        }
    }

    /** Runs a button; [done] is called once, when the widgets are up to date (or after 9 seconds). */
    static void press(Context context, String action, Runnable done) {
        boolean[] finished = {false};
        Runnable finish = () -> {
            if (finished[0]) return;
            finished[0] = true;
            done.run();
        };
        Runnable send = () -> player.channel.invokeMethod("action", action, new MethodChannel.Result() {
            @Override
            public void success(@Nullable Object o) {
                finish.run();
            }

            @Override
            public void error(@NonNull String code, @Nullable String message, @Nullable Object details) {
                Log.w("SpotVaultWidgets", action + ": " + message);
                finish.run();
            }

            @Override
            public void notImplemented() {
                finish.run();
            }
        });
        if (player != null) {
            send.run();
        } else {
            waiting.add(send);
            startPlayer(context);
        }
        main.postDelayed(finish, 9000); // Android gives a button about 10 seconds.
    }

    /** Binding to the playback service starts the player without a screen. While music plays the service stays by itself. */
    private static void startPlayer(Context context) {
        ServiceConnection connection = new ServiceConnection() {
            @Override
            public void onServiceConnected(ComponentName name, IBinder service) {}

            @Override
            public void onServiceDisconnected(ComponentName name) {}
        };
        Intent i = new Intent("android.media.browse.MediaBrowserService").setClassName(context, "com.ryanheise.audioservice.AudioService");
        boolean bound = context.bindService(i, connection, Context.BIND_AUTO_CREATE);
        Log.i("SpotVaultWidgets", "starting the player: " + bound);
        main.postDelayed(() -> context.unbindService(connection), 30000);
    }

    /** The widget as a picture, for the test on GitHub's emulator. */
    private byte[] draw(String name) {
        SpotWidget widget = name.equals("listening") ? new ListeningWidget() : name.equals("everything") ? new EverythingWidget() : new PlayerWidget();
        float dp = context.getResources().getDisplayMetrics().density;
        int w = Math.round(320 * dp), h = Math.round(widget.usualHeight() * dp);
        View v = widget.views(context, 320, widget.usualHeight()).apply(context, new FrameLayout(context));
        v.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
        v.layout(0, 0, w, h);
        Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        v.draw(new Canvas(b));
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        b.compress(Bitmap.CompressFormat.PNG, 100, out);
        return out.toByteArray();
    }
}
