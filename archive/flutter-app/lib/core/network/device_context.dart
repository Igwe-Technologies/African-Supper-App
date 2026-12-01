import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' as io show Platform;

/// Resolves the `platform` value expected by the backend's
/// `DeviceContextSerializer` (apps/authentication/serializers.py -
/// `Platform.choices`: android | ios | web).
String resolvePlatform() {
  if (kIsWeb) return 'web';
  try {
    if (io.Platform.isAndroid) return 'android';
    if (io.Platform.isIOS) return 'ios';
  } catch (_) {
    // dart:io unavailable in some contexts (e.g. certain test runners);
    // fall back below.
  }
  return 'web';
}

String resolveDeviceName() {
  if (kIsWeb) return 'Web Browser';
  try {
    if (io.Platform.isAndroid) return 'Android Device';
    if (io.Platform.isIOS) return 'iOS Device';
  } catch (_) {}
  return 'Unknown Device';
}
