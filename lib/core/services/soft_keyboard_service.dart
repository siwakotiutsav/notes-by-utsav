import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'settings_service.dart';

/// Platform abstraction for Android soft-keyboard suppression so both live
/// Android tablet execution and automated unit/widget tests share identical logic.
abstract class SoftKeyboardPlatformBridge {
  Future<void> setNativeSuppressed(bool suppressed);
  Future<void> hideSoftKeyboardNow();
}

class MethodChannelSoftKeyboardBridge implements SoftKeyboardPlatformBridge {
  const MethodChannelSoftKeyboardBridge();

  static const _channel = MethodChannel('com.utsav.notesbyutsav/keyboard');

  @override
  Future<void> setNativeSuppressed(bool suppressed) async {
    try {
      await _channel.invokeMethod('setSoftKeyboardSuppressed', {
        'enabled': suppressed,
      });
    } on PlatformException {
      // Non-Android / desktop environment: safely no-op.
    } on MissingPluginException {
      // Widget test environment: safely no-op.
    }
    if (suppressed) {
      await _hideViaFlutterTextInput();
    }
  }

  @override
  Future<void> hideSoftKeyboardNow() async {
    await _hideViaFlutterTextInput();
    try {
      await _channel.invokeMethod('hideSoftKeyboardNow');
    } on PlatformException {
      // Safely no-op.
    } on MissingPluginException {
      // Safely no-op.
    }
  }

  Future<void> _hideViaFlutterTextInput() async {
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    } catch (_) {
      // Safely no-op in headless unit tests.
    }
  }
}

/// Manages the persisted "Soft Keyboard Toggle" (S Pen / Keyboard Lock) mode.
///
/// When [isSuppressed] is `true`:
/// - Native Android `MainActivity` enforces `SOFT_INPUT_STATE_ALWAYS_HIDDEN`
///   and actively dismisses the IME during `onConfigurationChanged` (e.g., when
///   a detachable Samsung Book Cover Keyboard is disconnected or folded back).
/// - Flutter hides `SystemChannels.textInput` and clears stray input focus.
/// - Works seamlessly alongside S Pen palm rejection and unbuffered stylus input.
///
/// When [isSuppressed] is `false`:
/// - Normal Android soft-keyboard behavior is restored immediately.
class SoftKeyboardController extends ChangeNotifier {
  SoftKeyboardController({
    required this.settingsController,
    SoftKeyboardPlatformBridge? bridge,
  }) : _bridge = bridge ?? const MethodChannelSoftKeyboardBridge();

  final SettingsController settingsController;
  final SoftKeyboardPlatformBridge _bridge;

  bool get isSuppressed => settingsController.settings.softKeyboardSuppressed;

  /// Applies the persisted preference on app startup.
  Future<void> applyPersistedPreference() async {
    await _bridge.setNativeSuppressed(isSuppressed);
  }

  /// Sets soft-keyboard suppression on or off, persists it locally, and updates
  /// Android native IME behavior immediately.
  Future<void> setSuppressed(bool suppressed) async {
    if (suppressed != isSuppressed) {
      await settingsController.update(
        settingsController.settings.copyWith(softKeyboardSuppressed: suppressed),
      );
    }
    if (suppressed) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    await _bridge.setNativeSuppressed(suppressed);
    notifyListeners();
  }

  /// Convenience 1-tap toggle for the main note/canvas toolbar.
  Future<bool> toggle() async {
    final next = !isSuppressed;
    await setSuppressed(next);
    return next;
  }

  /// Safety guard called when window metrics or focus change while suppressed
  /// (e.g., immediately after detaching/folding a physical keyboard).
  Future<void> enforceSuppressionIfActive() async {
    if (!isSuppressed) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await _bridge.hideSoftKeyboardNow();
  }
}
