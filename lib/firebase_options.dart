import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Initializes Firebase cleanly when `android/app/google-services.json` (or
/// explicit `--dart-define` FlutterFire options) are present.
///
/// If the Firebase Console project has not yet been bound to this build,
/// initialization fails gracefully without crashing so Notes by Utsav runs
/// 100% offline-first and transparently reports setup status in Account/Sync.
class FirebaseBootstrap {
  FirebaseBootstrap._();

  static bool _isInitialized = false;
  static String? _statusMessage;

  static bool get isConfigured => _isInitialized;
  static String get statusMessage =>
      _statusMessage ??
      (_isInitialized
          ? 'Connected to Firebase project.'
          : 'Firebase project not yet bound (add android/app/google-services.json).');

  static Future<bool> tryInitialize() async {
    if (_isInitialized) return true;
    try {
      if (Firebase.apps.isNotEmpty) {
        _isInitialized = true;
        _statusMessage = 'Connected to Firebase project.';
        return true;
      }

      const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
      const appId = String.fromEnvironment('FIREBASE_APP_ID');
      const senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
      const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
      const storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');

      if (apiKey.isNotEmpty && appId.isNotEmpty && projectId.isNotEmpty) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: apiKey,
            appId: appId,
            messagingSenderId: senderId,
            projectId: projectId,
            storageBucket: storageBucket,
          ),
        );
      } else {
        // Uses native Android google-services.json if present in the APK.
        await Firebase.initializeApp();
      }
      _isInitialized = true;
      _statusMessage = 'Connected to Firebase project.';
      return true;
    } catch (e) {
      _isInitialized = false;
      _statusMessage =
          'Offline mode active. Configure Firebase (google-services.json) to enable Google Sign-In and cloud sync.';
      if (kDebugMode) {
        debugPrint('FirebaseBootstrap: $e');
      }
      return false;
    }
  }
}
