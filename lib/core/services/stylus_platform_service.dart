import 'package:flutter/services.dart';

/// Bridges to Android MainActivity for Samsung S Pen low-latency unbuffered
/// MotionEvent dispatch and hardware metadata.
class StylusPlatformService {
  StylusPlatformService._();

  static const _channel = MethodChannel('com.utsav.notesbyutsav/stylus');

  static Future<void> setUnbufferedStylus(bool enabled) async {
    try {
      await _channel.invokeMethod('setUnbufferedStylus', {'enabled': enabled});
    } on PlatformException {
      // Non-Android / test environment: safely no-op.
    } on MissingPluginException {
      // Widget test environment: safely no-op.
    }
  }

  static Future<Map<String, dynamic>> getDeviceInfo() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      return result ?? const {};
    } catch (_) {
      return const {'manufacturer': 'Unknown', 'isSamsung': false};
    }
  }
}
