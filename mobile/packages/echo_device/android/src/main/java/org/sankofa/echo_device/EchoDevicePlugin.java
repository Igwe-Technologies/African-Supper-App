package org.sankofa.echo_device;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.os.Build;
import android.os.StatFs;

import androidx.annotation.NonNull;
import java.util.HashMap;
import java.util.Map;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

public final class EchoDevicePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private Context app;
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        app = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "echo/device");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
        app = null;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (!call.method.equals("status")) {
            result.notImplemented();
            return;
        }
        ConnectivityManager cm = (ConnectivityManager) app.getSystemService(Context.CONNECTIVITY_SERVICE);
        boolean restricted = Build.VERSION.SDK_INT >= 24 && cm != null &&
            cm.getRestrictBackgroundStatus() == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED;
        Long freeBytes;
        try {
            freeBytes = new StatFs(app.getFilesDir().getPath()).getAvailableBytes();
        } catch (IllegalArgumentException e) {
            freeBytes = null;
        }
        Map<String, Object> status = new HashMap<>();
        status.put("network", connection(cm));
        status.put("restricted", restricted);
        status.put("free_bytes", freeBytes);
        result.success(status);
    }

    @SuppressWarnings("deprecation")
    private static String connection(ConnectivityManager cm) {
        if (cm == null) return "unknown";
        Network active = cm.getActiveNetwork();
        if (active == null) return "offline";
        NetworkCapabilities caps = cm.getNetworkCapabilities(active);
        // Echo can be reachable even when Android has not validated its probe.
        if (caps == null || !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) return "unknown";
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return "wifi";
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) return "unknown";
        if (Build.VERSION.SDK_INT >= 28) {
            return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING) ? "mobile" : "roaming";
        }
        NetworkInfo network = cm.getActiveNetworkInfo();
        return network == null ? "unknown" : network.isRoaming() ? "roaming" : "mobile";
    }
}
