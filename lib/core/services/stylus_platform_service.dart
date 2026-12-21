import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../features/handwriting/canvas_widget.dart';
import '../models/models.dart';

class StylusCapabilityInfo {
  const StylusCapabilityInfo({
    required this.manufacturer,
    required this.model,
    required this.isSamsung,
    required this.hasStylusHardware,
    required this.supportsStylusSideButton,
    required this.supportsAirActionsSdk,
    required this.capabilitySummary,
  });

  final String manufacturer;
  final String model;
  final bool isSamsung;
  final bool hasStylusHardware;
  final bool supportsStylusSideButton;
  final bool supportsAirActionsSdk;
  final String capabilitySummary;

  static const StylusCapabilityInfo unsupportedFallback = StylusCapabilityInfo(
    manufacturer: 'Unknown',
    model: 'Unknown',
    isSamsung: false,
    hasStylusHardware: false,
    supportsStylusSideButton: false,
    supportsAirActionsSdk: false,
    capabilitySummary:
        'Stylus side-button hardware was not detected on this device. Use the toolbar Pen/Eraser quick-toggle button instead.',
  );

  factory StylusCapabilityInfo.fromMap(Map<String, dynamic> m) {
    return StylusCapabilityInfo(
      manufacturer: m['manufacturer']?.toString() ?? 'Unknown',
      model: m['model']?.toString() ?? 'Unknown',
      isSamsung: m['isSamsung'] == true,
      hasStylusHardware: m['hasStylusHardware'] == true,
      supportsStylusSideButton: m['supportsStylusSideButton'] == true,
      supportsAirActionsSdk: m['supportsAirActionsSdk'] == true,
      capabilitySummary: m['capabilitySummary']?.toString() ??
          unsupportedFallback.capabilitySummary,
    );
  }
}

/// Snapshot of a user's active pen settings preserved across Pen ↔ Eraser toggles.
class SavedPenState {
  const SavedPenState({
    required this.penType,
    required this.color,
    required this.thickness,
    required this.opacity,
    required this.pressureResponse,
    required this.smoothing,
  });

  final PenType penType;
  final Color color;
  final double thickness;
  final double opacity;
  final double pressureResponse;
  final double smoothing;
}

class StylusToggleResult {
  const StylusToggleResult({
    required this.didSwitch,
    required this.nextTool,
    required this.restoredPen,
    required this.label,
  });

  final bool didSwitch;
  final CanvasTool nextTool;
  final SavedPenState? restoredPen;
  final String label;
}

/// Pure, unit-testable debounce & double-press timing detector for S Pen buttons.
class StylusDoublePressDetector {
  StylusDoublePressDetector({
    this.minIntervalMs = 65,
    this.maxIntervalMs = 420,
  });

  final int minIntervalMs;
  final int maxIntervalMs;
  int _lastPressMs = 0;

  /// Records a stylus button press at [timestampMs]. Returns true ONLY when a
  /// deliberate double-press occurs within `[minIntervalMs, maxIntervalMs]`.
  bool registerPress(int timestampMs) {
    if (_lastPressMs == 0) {
      _lastPressMs = timestampMs;
      return false;
    }
    final delta = timestampMs - _lastPressMs;
    if (delta < minIntervalMs) {
      // Ignore switch bounce / accidental double-contact.
      return false;
    }
    if (delta <= maxIntervalMs) {
      // Reset so a rapid triple-press never triggers twice.
      _lastPressMs = 0;
      return true;
    }
    _lastPressMs = timestampMs;
    return false;
  }
}

/// Pure, unit-testable state machine for S Pen double-press Pen ↔ Eraser switching.
/// Preserves the exact pen type, color, thickness, opacity, pressure, and smoothing.
class StylusToolToggleController {
  SavedPenState? _savedPen;
  CanvasTool _lastEraserTool = CanvasTool.strokeEraser;

  SavedPenState? get savedPen => _savedPen;

  StylusToggleResult toggle({
    required SPenDoublePressAction action,
    required CanvasTool currentTool,
    required SavedPenState currentPen,
  }) {
    if (action == SPenDoublePressAction.disabled) {
      return StylusToggleResult(
        didSwitch: false,
        nextTool: currentTool,
        restoredPen: null,
        label: 'Disabled',
      );
    }

    final isCurrentlyEraser = currentTool == CanvasTool.strokeEraser ||
        currentTool == CanvasTool.partialEraser;

    if (!isCurrentlyEraser) {
      _savedPen = currentPen;
      return StylusToggleResult(
        didSwitch: true,
        nextTool: _lastEraserTool,
        restoredPen: null,
        label: _lastEraserTool == CanvasTool.partialEraser
            ? 'Partial Eraser'
            : 'Eraser',
      );
    } else {
      _lastEraserTool = currentTool;
      final restore = _savedPen ?? currentPen;
      return StylusToggleResult(
        didSwitch: true,
        nextTool: CanvasTool.pen,
        restoredPen: restore,
        label: restore.penType.label,
      );
    }
  }
}

/// Bridges to Android MainActivity for Samsung S Pen low-latency unbuffered
/// MotionEvent dispatch, hardware capability detection, and button double-press events.
class StylusPlatformService {
  StylusPlatformService._();

  static const _channel = MethodChannel('com.utsav.notesbyutsav/stylus');
  static final StreamController<String> _doublePressController =
      StreamController<String>.broadcast();
  static bool _handlerRegistered = false;

  /// Stream emitting whenever Android detects a clean S Pen button double-press.
  static Stream<String> get onStylusDoublePress {
    ensureInitialized();
    return _doublePressController.stream;
  }

  static void ensureInitialized() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onStylusDoublePress') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        final src = args?['source']?.toString() ?? 'stylus_button';
        _doublePressController.add(src);
      }
    });
  }

  static Future<void> setUnbufferedStylus(bool enabled) async {
    ensureInitialized();
    try {
      await _channel.invokeMethod('setUnbufferedStylus', {'enabled': enabled});
    } on PlatformException {
      // Non-Android / test environment: safely no-op.
    } on MissingPluginException {
      // Widget test environment: safely no-op.
    }
  }

  static Future<StylusCapabilityInfo> getStylusCapabilities() async {
    ensureInitialized();
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('getStylusCapabilities');
      if (result != null && result.isNotEmpty) {
        return StylusCapabilityInfo.fromMap(result);
      }
    } catch (_) {}
    return StylusCapabilityInfo.unsupportedFallback;
  }

  static Future<Map<String, dynamic>> getDeviceInfo() async {
    ensureInitialized();
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      return result ?? const {};
    } catch (_) {
      return const {'manufacturer': 'Unknown', 'isSamsung': false};
    }
  }
}
