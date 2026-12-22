package com.spotvault.widgets;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Shader;
import android.util.LruCache;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Locale;
import org.json.JSONException;
import org.json.JSONObject;

/** What the widgets show (sent by lib/home_widgets.dart), kept in a file for when the app is closed. */
final class WidgetData {
    private static final int GLOW = 24;
    /** The small covers in use: file, date and size -> {cover, glow}. */
    private static final LruCache<String, Bitmap[]> covers = new LruCache<>(6);

    private WidgetData() {}

    static File file(Context context) {
        return new File(context.getFilesDir(), "widgets.json");
    }

    static synchronized void save(Context context, String json) throws IOException {
        File tmp = new File(context.getFilesDir(), "widgets.json.tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(json.getBytes(StandardCharsets.UTF_8));
        }
        if (!tmp.renameTo(file(context))) throw new IOException("widgets.json not replaced");
    }

    static synchronized JSONObject read(Context context) {
        try {
            return new JSONObject(new String(Files.readAllBytes(file(context).toPath()), StandardCharsets.UTF_8));
        } catch (IOException | JSONException e) {
            return new JSONObject();
        }
    }

    /** Loads the small cover and its glow once per cover. */
    private static synchronized Bitmap[] load(String path) {
        File f = new File(path);
        String key = path + "|" + f.lastModified() + "|" + f.length();
        Bitmap[] have = covers.get(key);
        if (have != null) return have;
        if (path.isEmpty() || !f.exists()) return new Bitmap[2];
        BitmapFactory.Options size = new BitmapFactory.Options();
        size.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, size);
        BitmapFactory.Options small = new BitmapFactory.Options();
        small.inSampleSize = Math.max(1, Integer.highestOneBit(Math.max(1, Math.min(size.outWidth, size.outHeight) / 200)));
        Bitmap b = BitmapFactory.decodeFile(path, small);
        if (b == null) return new Bitmap[2];
        Bitmap[] made = {b, tone(b)};
        covers.put(key, made);
        return made;
    }

    static synchronized Bitmap cover(String path, int size) {
        Bitmap b = load(path)[0];
        return b == null ? null : rounded(b, size, size, size * 0.26f);
    }

    static synchronized Bitmap glow(String path, int width, int height, float radius) {
        Bitmap b = load(path)[1];
        return b == null ? null : rounded(b, width, height, radius);
    }

    /** The picture filling width x height, with round corners. */
    private static Bitmap rounded(Bitmap from, int width, int height, float radius) {
        Bitmap to = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        float k = Math.max(width / (float) from.getWidth(), height / (float) from.getHeight());
        Matrix m = new Matrix();
        m.setScale(k, k);
        m.postTranslate((width - from.getWidth() * k) / 2, (height - from.getHeight() * k) / 2);
        BitmapShader shader = new BitmapShader(from, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
        shader.setLocalMatrix(m);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        paint.setShader(shader);
        new Canvas(to).drawRoundRect(0, 0, width, height, radius, radius, paint);
        return to;
    }

    /** Listening per day in milliseconds, for the last seven days; today is last. */
    static long[] week(JSONObject s) {
        long[] week = new long[7];
        JSONObject days = s.optJSONObject("days");
        for (int i = 0; days != null && i < 7; i++) {
            Calendar d = Calendar.getInstance();
            d.add(Calendar.DAY_OF_MONTH, i - 6);
            week[i] = days.optLong(String.format(Locale.ROOT, "%04d-%02d-%02d", d.get(Calendar.YEAR), d.get(Calendar.MONTH) + 1, d.get(Calendar.DAY_OF_MONTH)));
        }
        return week;
    }

    /** "48m", "5h 12m" */
    static String time(long[] week) {
        long ms = 0;
        for (long d : week) ms += d;
        long m = ms / 60000;
        return m < 60 ? m + "m" : m % 60 == 0 ? m / 60 + "h" : m / 60 + "h " + m % 60 + "m";
    }

    /** Seven bars, the longest day in white. */
    static Bitmap bars(long[] week, int width, int height) {
        Bitmap to = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(to);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        long most = 1;
        for (long d : week) most = Math.max(most, d);
        float gap = width * 0.035f, bar = (width - gap * 6) / 7, round = bar * 0.22f;
        for (int i = 0; i < 7; i++) {
            float h = Math.max(height * 0.07f, height * (float) week[i] / most), x = i * (bar + gap);
            paint.setColor(week[i] == most ? 0xFFFFFFFF : 0x5CFFFFFF);
            canvas.drawRoundRect(x, height - h, x + bar, height, round, round, paint);
        }
        return to;
    }

    private static int clamp(double v) {
        return (int) Math.max(0, Math.min(255, Math.round(v)));
    }

    private static double linear(int v) {
        double c = v / 255.0;
        return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    }

    /** The same sums as toneGlow in lib/ui/glass.dart (dark): dark enough for white text on every cover. */
    private static Bitmap tone(Bitmap from) {
        // By halves, so every pixel counts: in one step a fine line in the cover becomes a row of dots.
        while (from.getWidth() >= GLOW * 2 && from.getHeight() >= GLOW * 2) {
            from = Bitmap.createScaledBitmap(from, from.getWidth() / 2, from.getHeight() / 2, true);
        }
        Bitmap small = Bitmap.createScaledBitmap(from, GLOW, GLOW, true).copy(Bitmap.Config.ARGB_8888, true);
        int[] px = new int[GLOW * GLOW];
        small.getPixels(px, 0, GLOW, 0, 0, GLOW, GLOW);
        double[] light = new double[px.length];
        for (int i = 0; i < px.length; i++) {
            int r = px[i] >> 16 & 255, g = px[i] >> 8 & 255, b = px[i] & 255;
            double grey = 0.299 * r + 0.587 * g + 0.114 * b;
            r = clamp(grey + (r - grey) * 1.2);
            g = clamp(grey + (g - grey) * 1.2);
            b = clamp(grey + (b - grey) * 1.2);
            px[i] = r << 16 | g << 8 | b;
            light[i] = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
        }
        Arrays.sort(light);
        double bright = light[(int) (light.length * 0.92)];
        double k = bright <= 0.075 ? 1 : Math.pow(0.075 / bright, 1 / 2.2);
        for (int i = 0; i < px.length; i++) {
            int r = clamp((px[i] >> 16 & 255) * k + 4), g = clamp((px[i] >> 8 & 255) * k + 3), b = clamp((px[i] & 255) * k + 7);
            px[i] = 255 << 24 | r << 16 | g << 8 | b;
        }
        small.setPixels(px, 0, GLOW, 0, 0, GLOW, GLOW);
        return small;
    }
}
