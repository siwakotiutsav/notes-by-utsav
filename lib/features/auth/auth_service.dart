import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../../core/database/app_database.dart';
import '../../firebase_options.dart';

class AuthAccount {
  const AuthAccount({
    required this.uid,
    required this.email,
    required this.displayName,
    this.photoUrl,
    this.isOffline = false,
  });

  final String uid;
  final String email;
  final String displayName;
  final String? photoUrl;
  final bool isOffline;

  static const AuthAccount offline = AuthAccount(
    uid: AppDatabase.localOwnerUid,
    email: 'Local Device Only',
    displayName: 'Offline Notebook',
    isOffline: true,
  );
}

/// Abstract auth provider so both live Firebase+GoogleSignIn and unit-test
/// harnesses share identical account isolation and session lifecycle logic.
abstract class AuthGateway {
  Stream<AuthAccount?> authStateChanges();
  AuthAccount? currentAccount();
  Future<AuthAccount?> signInWithGoogle({bool forceAccountChooser = false});
  Future<void> signOut();
  Future<void> deleteAccount();
  Future<void> refreshSession();
}

class FirebaseGoogleAuthGateway implements AuthGateway {
  FirebaseGoogleAuthGateway({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
  })  : _auth = auth,
        _googleSignIn = googleSignIn ?? GoogleSignIn(scopes: const ['email', 'profile']);

  FirebaseAuth? _auth;
  final GoogleSignIn _googleSignIn;

  FirebaseAuth get _firebaseAuth => _auth ??= FirebaseAuth.instance;

  AuthAccount? _mapUser(User? user) {
    if (user == null) return null;
    return AuthAccount(
      uid: user.uid,
      email: user.email ?? '',
      displayName: user.displayName ?? user.email ?? 'Google User',
      photoUrl: user.photoURL,
    );
  }

  @override
  Stream<AuthAccount?> authStateChanges() {
    if (!FirebaseBootstrap.isConfigured) {
      return const Stream.empty();
    }
    return _firebaseAuth.authStateChanges().map(_mapUser);
  }

  @override
  AuthAccount? currentAccount() {
    if (!FirebaseBootstrap.isConfigured) return null;
    return _mapUser(_firebaseAuth.currentUser);
  }

  @override
  Future<AuthAccount?> signInWithGoogle({bool forceAccountChooser = false}) async {
    if (!FirebaseBootstrap.isConfigured) {
      throw StateError(
        'Firebase is not yet configured in this build. Follow docs/firebase-setup.md '
        'to add your google-services.json and release SHA-1/SHA-256 fingerprints.',
      );
    }
    if (forceAccountChooser) {
      await _googleSignIn.signOut();
    }
    final googleUser = await _googleSignIn.signIn();
    if (googleUser == null) return null; // User cancelled picker

    final googleAuth = await googleUser.authentication;
    if (googleAuth.idToken == null && googleAuth.accessToken == null) {
      throw StateError(
        'Google Sign-In did not return valid OAuth credentials. Verify SHA-1/SHA-256 fingerprints in Firebase Console.',
      );
    }

    final credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    final result = await _firebaseAuth.signInWithCredential(credential);
    return _mapUser(result.user);
  }

  @override
  Future<void> signOut() async {
    if (!FirebaseBootstrap.isConfigured) return;
    await _googleSignIn.signOut();
    await _firebaseAuth.signOut();
  }

  @override
  Future<void> deleteAccount() async {
    if (!FirebaseBootstrap.isConfigured) return;
    await _firebaseAuth.currentUser?.delete();
    await _googleSignIn.signOut();
  }

  @override
  Future<void> refreshSession() async {
    if (!FirebaseBootstrap.isConfigured) return;
    final user = _firebaseAuth.currentUser;
    if (user != null) {
      await user.reload();
      await user.getIdToken(true);
    }
  }
}

/// Manages Google login, offline mode, safe account switching, session restore,
/// and consent-based local-to-cloud merging.
class AuthController extends ChangeNotifier {
  AuthController({AuthGateway? gateway})
      : _gateway = gateway ?? FirebaseGoogleAuthGateway();

  final AuthGateway _gateway;
  StreamSubscription<AuthAccount?>? _sub;

  AuthAccount _account = AuthAccount.offline;
  bool _busy = false;
  String? _lastError;

  AuthAccount get account => _account;
  bool get isSignedIn => !_account.isOffline;
  bool get isBusy => _busy;
  String? get lastError => _lastError;
  String get activeOwnerUid => _account.uid;

  Future<void> initialize() async {
    final restored = _gateway.currentAccount();
    if (restored != null) {
      _account = restored;
      try {
        await _gateway.refreshSession();
      } catch (_) {
        _lastError =
            'Your previous Google session expired. Sign in again to resume cloud sync; your local notes remain safe.';
      }
    }
    _sub?.cancel();
    _sub = _gateway.authStateChanges().listen((next) {
      _account = next ?? AuthAccount.offline;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<bool> signInWithGoogle({bool switchAccount = false}) async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final signedIn = await _gateway.signInWithGoogle(
        forceAccountChooser: switchAccount,
      );
      if (signedIn == null) {
        _busy = false;
        notifyListeners();
        return false;
      }
      _account = signedIn;
      _busy = false;
      notifyListeners();
      return true;
    } on FirebaseAuthException catch (e) {
      _lastError = _friendlyAuthError(e);
      _busy = false;
      notifyListeners();
      return false;
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  /// Signs out cleanly without deleting local device notes.
  Future<void> signOut() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await _gateway.signOut();
      _account = AuthAccount.offline;
    } catch (e) {
      _lastError = 'Sign-out encountered an issue: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> deleteSignedInAccount() async {
    if (!isSignedIn) return false;
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await _gateway.deleteAccount();
      _account = AuthAccount.offline;
      _busy = false;
      notifyListeners();
      return true;
    } catch (e) {
      _lastError =
          'Account deletion requires recent authentication. Sign out and sign back in, then retry. ($e)';
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  String _friendlyAuthError(FirebaseAuthException e) {
    switch (e.code) {
      case 'network-request-failed':
        return 'No internet connection. You can continue working offline and sign in later.';
      case 'user-disabled':
        return 'This Google account has been disabled.';
      case 'invalid-credential':
      case 'credential-already-in-use':
        return 'Google authentication credentials could not be verified. Please try again.';
      case 'requires-recent-login':
        return 'For your security, please sign in again before completing this action.';
      default:
        return e.message ?? 'Authentication failed (${e.code}).';
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
