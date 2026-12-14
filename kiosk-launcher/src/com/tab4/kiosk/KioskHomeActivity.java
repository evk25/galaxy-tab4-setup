package com.tab4.kiosk;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.net.ConnectivityManager;
import android.net.NetworkInfo;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Lightweight Android 4.4+ HOME launcher that waits for Wi-Fi after boot and
 * opens a configurable URL in Gecko Browser (com.example.geckobrowser).
 *
 * The default address can be set directly on the tablet via the "Set Default Address"
 * button (stored in SharedPreferences), or seeded via ADB:
 *   adb shell am start -n com.tab4.kiosk/.KioskHomeActivity --es set_url "http://192.168.x.x:8000/kiosk/"
 *   adb shell settings put global kiosk_target_url "http://192.168.x.x:8000/kiosk/"
 *   adb shell settings put global kiosk_fullscreen 1
 *   adb shell settings put global kiosk_launch_delay_ms 2000
 *   adb shell settings put global kiosk_paused 0
 */
public class KioskHomeActivity extends Activity {

    private static final String PREFS_NAME = "kiosk_prefs";
    private static final String PREF_TARGET_URL = "target_url";
    private static final String EXTRA_SET_URL = "set_url";

    private static final String KEY_TARGET_URL = "kiosk_target_url";
    private static final String LEGACY_KEY_TARGET_URL = "tab4_target_url";
    private static final String KEY_BROWSER_PKG = "kiosk_browser_pkg";
    private static final String LEGACY_KEY_BROWSER_PKG = "tab4_browser_pkg";
    private static final String KEY_LAUNCH_DELAY_MS = "kiosk_launch_delay_ms";
    private static final String LEGACY_KEY_LAUNCH_DELAY_MS = "tab4_launch_delay_ms";
    private static final String KEY_KIOSK_PAUSED = "kiosk_paused";
    private static final String LEGACY_KEY_KIOSK_PAUSED = "tab4_kiosk_paused";
    private static final String KEY_FULLSCREEN = "kiosk_fullscreen";
    private static final String EXTRA_GECKO_FULLSCREEN = "com.example.geckobrowser.EXTRA_FULLSCREEN";

    private static final String DEFAULT_BROWSER_PKG = "com.example.geckobrowser";
    private static final int DEFAULT_LAUNCH_DELAY_MS = 2000;
    private static final int WIFI_POLL_INTERVAL_MS = 1500;
    private static final int MAX_WIFI_WAIT_ATTEMPTS = 20; // ~30 seconds

    private final Handler handler = new Handler(Looper.getMainLooper());
    private TextView statusView;
    private TextView urlView;
    private int wifiAttempts = 0;
    private boolean dialogOpen = false;

    private final Runnable checkAndLaunch = new Runnable() {
        @Override
        public void run() {
            if (isFinishing() || dialogOpen) {
                return;
            }
            if (isKioskPaused()) {
                statusView.setText("Kiosk paused (kiosk_paused=1)");
                return;
            }
            if (getTargetUrl() == null) {
                statusView.setText("No server address configured");
                urlView.setText("Tap \"Set Default Address\" below");
                return;
            }
            if (isNetworkConnected() || wifiAttempts >= MAX_WIFI_WAIT_ATTEMPTS) {
                launchBrowser();
            } else {
                wifiAttempts++;
                statusView.setText("Waiting for Wi-Fi (" + wifiAttempts + "/" + MAX_WIFI_WAIT_ATTEMPTS + ")...");
                handler.postDelayed(this, WIFI_POLL_INTERVAL_MS);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        // Dismiss swipe keyguard on boot so the kiosk site loads hands-free.
        getWindow().addFlags(
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
                        | WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
                        | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON);

        applyUrlFromIntent(getIntent());

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#111111"));
        root.setGravity(Gravity.CENTER);
        root.setPadding(48, 48, 48, 48);

        statusView = new TextView(this);
        statusView.setTextColor(Color.WHITE);
        statusView.setTextSize(20);
        statusView.setGravity(Gravity.CENTER);
        root.addView(statusView);

        urlView = new TextView(this);
        urlView.setTextColor(Color.parseColor("#999999"));
        urlView.setTextSize(14);
        urlView.setGravity(Gravity.CENTER);
        urlView.setPadding(0, 12, 0, 36);
        root.addView(urlView);

        LinearLayout buttons = new LinearLayout(this);
        buttons.setOrientation(LinearLayout.HORIZONTAL);
        buttons.setGravity(Gravity.CENTER);

        Button openBtn = new Button(this);
        openBtn.setText("Open Now");
        openBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                handler.removeCallbacks(checkAndLaunch);
                if (getTargetUrl() == null) {
                    showSetUrlDialog();
                } else {
                    launchBrowser();
                }
            }
        });
        buttons.addView(openBtn);

        Button setUrlBtn = new Button(this);
        setUrlBtn.setText("Set Default Address");
        setUrlBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                handler.removeCallbacks(checkAndLaunch);
                showSetUrlDialog();
            }
        });
        buttons.addView(setUrlBtn);

        Button wifiBtn = new Button(this);
        wifiBtn.setText("Wi-Fi");
        wifiBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                handler.removeCallbacks(checkAndLaunch);
                startActivity(new Intent(Settings.ACTION_WIFI_SETTINGS));
            }
        });
        buttons.addView(wifiBtn);

        Button settingsBtn = new Button(this);
        settingsBtn.setText("Settings");
        settingsBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                handler.removeCallbacks(checkAndLaunch);
                startActivity(new Intent(Settings.ACTION_SETTINGS));
            }
        });
        buttons.addView(settingsBtn);

        root.addView(buttons);
        setContentView(root);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        applyUrlFromIntent(intent);
    }

    @Override
    protected void onResume() {
        super.onResume();
        handler.removeCallbacks(checkAndLaunch);
        wifiAttempts = 0;

        if (dialogOpen) {
            return;
        }

        String url = getTargetUrl();
        if (url == null) {
            statusView.setText("No server address configured");
            urlView.setText("Tap \"Set Default Address\" below");
            return;
        }
        urlView.setText(url);

        if (isKioskPaused()) {
            statusView.setText("Kiosk paused (kiosk_paused=1)");
            return;
        }

        if (isNetworkConnected()) {
            statusView.setText("Opening site...");
            handler.postDelayed(checkAndLaunch, getLaunchDelayMs());
        } else {
            statusView.setText("Waiting for Wi-Fi...");
            handler.postDelayed(checkAndLaunch, WIFI_POLL_INTERVAL_MS);
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        handler.removeCallbacks(checkAndLaunch);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        handler.removeCallbacks(checkAndLaunch);
    }

    private void showSetUrlDialog() {
        dialogOpen = true;
        final EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        input.setSingleLine(true);
        input.setHint("http://192.168.x.x:8000/kiosk/");
        String current = getTargetUrl();
        if (current != null) {
            input.setText(current);
            input.setSelection(current.length());
        }

        AlertDialog dialog = new AlertDialog.Builder(this)
                .setTitle("Set Default Address")
                .setMessage("Enter the server IP or URL (defaults to http:// if omitted):")
                .setView(input)
                .setPositiveButton("Save & Open", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface d, int which) {
                        dialogOpen = false;
                        String normalized = normalizeUrl(input.getText().toString());
                        if (normalized != null) {
                            saveLocalUrl(normalized);
                            urlView.setText(normalized);
                            statusView.setText("Opening site...");
                            launchBrowser();
                        } else {
                            statusView.setText("No server address configured");
                            urlView.setText("Tap \"Set Default Address\" below");
                        }
                    }
                })
                .setNegativeButton("Cancel", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface d, int which) {
                        dialogOpen = false;
                        statusView.setText("Ready");
                    }
                })
                .setOnCancelListener(new DialogInterface.OnCancelListener() {
                    @Override
                    public void onCancel(DialogInterface d) {
                        dialogOpen = false;
                        statusView.setText("Ready");
                    }
                })
                .create();

        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        dialog.show();
    }

    private void applyUrlFromIntent(Intent intent) {
        if (intent == null || !intent.hasExtra(EXTRA_SET_URL)) {
            return;
        }
        String normalized = normalizeUrl(intent.getStringExtra(EXTRA_SET_URL));
        if (normalized != null) {
            saveLocalUrl(normalized);
        }
    }

    private void saveLocalUrl(String url) {
        SharedPreferences prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE);
        prefs.edit().putString(PREF_TARGET_URL, url).commit();
    }

    private String normalizeUrl(String raw) {
        if (raw == null) {
            return null;
        }
        String trimmed = raw.trim();
        if (trimmed.isEmpty()) {
            return null;
        }
        if (!trimmed.startsWith("http://") && !trimmed.startsWith("https://")) {
            trimmed = "http://" + trimmed;
        }
        return trimmed;
    }

    private String getTargetUrl() {
        SharedPreferences prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE);
        String local = normalizeUrl(prefs.getString(PREF_TARGET_URL, null));
        if (local != null) {
            return local;
        }
        String global = normalizeUrl(Settings.Global.getString(getContentResolver(), KEY_TARGET_URL));
        if (global != null) {
            return global;
        }
        return normalizeUrl(Settings.Global.getString(getContentResolver(), LEGACY_KEY_TARGET_URL));
    }

    private String getBrowserPackage() {
        String val = Settings.Global.getString(getContentResolver(), KEY_BROWSER_PKG);
        if (val == null || val.trim().isEmpty()) {
            val = Settings.Global.getString(getContentResolver(), LEGACY_KEY_BROWSER_PKG);
        }
        if (val == null || val.trim().isEmpty()) {
            return DEFAULT_BROWSER_PKG;
        }
        return val.trim();
    }

    private int getLaunchDelayMs() {
        int val = Settings.Global.getInt(getContentResolver(), KEY_LAUNCH_DELAY_MS, -1);
        if (val < 0) {
            val = Settings.Global.getInt(getContentResolver(), LEGACY_KEY_LAUNCH_DELAY_MS, DEFAULT_LAUNCH_DELAY_MS);
        }
        return Math.max(0, Math.min(val, 15000));
    }

    private boolean isKioskPaused() {
        return Settings.Global.getInt(getContentResolver(), KEY_KIOSK_PAUSED, 0) == 1
                || Settings.Global.getInt(getContentResolver(), LEGACY_KEY_KIOSK_PAUSED, 0) == 1;
    }

    private boolean isFullScreenEnabled() {
        return Settings.Global.getInt(getContentResolver(), KEY_FULLSCREEN, 1) == 1;
    }

    private boolean isNetworkConnected() {
        ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) {
            return false;
        }
        NetworkInfo info = cm.getActiveNetworkInfo();
        return info != null && info.isConnected();
    }

    private void launchBrowser() {
        String url = getTargetUrl();
        if (url == null) {
            statusView.setText("No server address configured");
            urlView.setText("Tap \"Set Default Address\" below");
            return;
        }
        String browserPkg = getBrowserPackage();
        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
        intent.setPackage(browserPkg);
        intent.putExtra(EXTRA_GECKO_FULLSCREEN, isFullScreenEnabled());
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        try {
            startActivity(intent);
        } catch (Exception e) {
            // Fallback to any available browser if configured package isn't installed
            intent.setPackage(null);
            try {
                startActivity(intent);
            } catch (Exception ex) {
                statusView.setText("No browser installed (" + browserPkg + ")");
            }
        }
    }
}
