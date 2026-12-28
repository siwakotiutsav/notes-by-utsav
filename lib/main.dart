import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'core/branding/app_branding.dart';
import 'core/database/app_database.dart';
import 'core/services/saf_sync_service.dart';
import 'core/services/settings_service.dart';
import 'core/services/soft_keyboard_service.dart';
import 'core/services/stylus_platform_service.dart';
import 'core/theme/app_theme.dart';
import 'features/audio/audio_note_service.dart';
import 'features/auth/auth_service.dart';
import 'features/auth/welcome_screen.dart';
import 'features/backup/backup_service.dart';
import 'features/dashboard/home_dashboard_screen.dart';
import 'features/drive/google_drive_sync_service.dart';
import 'features/notebooks/notebook_repository.dart';
import 'features/sync/cloud_sync_service.dart';
import 'features/wifi_sync/wifi_sync_service.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FirebaseBootstrap.tryInitialize();
  await StylusPlatformService.setUnbufferedStylus(true);

  final settingsController = SettingsController();
  await settingsController.load();

  final softKeyboardController =
      SoftKeyboardController(settingsController: settingsController);
  await softKeyboardController.applyPersistedPreference();

  final safSyncController =
      SafSyncController(settingsController: settingsController);
  await safSyncController.verifyPersistedAccess();

  final db = AppDatabase();
  final authController = AuthController();
  await authController.initialize();

  final libraryController = LibraryController(db: db, safSync: safSyncController);
  await libraryController.setActiveOwner(authController.activeOwnerUid);

  final syncController = CloudSyncController(db: db);
  syncController.startConnectivityMonitoring(
    activeUidProvider: () => authController.activeOwnerUid,
    autoSyncAllowedProvider: () =>
        settingsController.settings.autoCloudSync &&
        settingsController.settings.cloudConsentGranted,
  );
  await syncController.refreshPendingCount(authController.activeOwnerUid);

  final backupService = BackupRestoreService(db: db);
  final driveSyncController = GoogleDriveSyncController(
    db: db,
    backupService: backupService,
  );
  await driveSyncController.initialize(
    activeOwnerProvider: () => libraryController.ownerUid,
    syncEnabledProvider: () => settingsController.settings.googleDriveSyncEnabled,
  );

  final audioController = AudioNoteController(db: db);

  final wifiSyncController = WifiSyncController(db: db);
  await wifiSyncController.initialize(
    activeOwnerProvider: () => libraryController.ownerUid,
    autoSyncEnabledProvider: () =>
        settingsController.settings.wifiAutoSyncEnabled,
    onDataMerged: () => libraryController.refreshAll(),
  );

  runApp(NotesByUtsavApp(
    settingsController: settingsController,
    softKeyboardController: softKeyboardController,
    safSyncController: safSyncController,
    wifiSyncController: wifiSyncController,
    authController: authController,
    libraryController: libraryController,
    syncController: syncController,
    driveSyncController: driveSyncController,
    backupService: backupService,
    audioController: audioController,
  ));
}

class NotesByUtsavApp extends StatefulWidget {
  const NotesByUtsavApp({
    super.key,
    required this.settingsController,
    required this.softKeyboardController,
    required this.safSyncController,
    required this.wifiSyncController,
    required this.authController,
    required this.libraryController,
    required this.syncController,
    required this.driveSyncController,
    required this.backupService,
    required this.audioController,
  });

  final SettingsController settingsController;
  final SoftKeyboardController softKeyboardController;
  final SafSyncController safSyncController;
  final WifiSyncController wifiSyncController;
  final AuthController authController;
  final LibraryController libraryController;
  final CloudSyncController syncController;
  final GoogleDriveSyncController driveSyncController;
  final BackupRestoreService backupService;
  final AudioNoteController audioController;

  @override
  State<NotesByUtsavApp> createState() => _NotesByUtsavAppState();
}

class _NotesByUtsavAppState extends State<NotesByUtsavApp>
    with WidgetsBindingObserver {
  bool _unlocked = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.settingsController.settings.appLockEnabled) {
      _unlocked = false;
      _authenticateLock();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.wifiSyncController.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.driveSyncController.onAppResumed();
      widget.softKeyboardController.enforceSuppressionIfActive();
      widget.wifiSyncController.start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.wifiSyncController.stop();
    }
  }

  @override
  void didChangeMetrics() {
    if (!widget.softKeyboardController.isSuppressed) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isNotEmpty && views.first.viewInsets.bottom > 0) {
      widget.softKeyboardController.enforceSuppressionIfActive();
    }
  }

  Future<void> _authenticateLock() async {
    try {
      final localAuth = LocalAuthentication();
      final ok = await localAuth.authenticate(
        localizedReason: 'Unlock Notes by Utsav',
      );
      if (mounted) setState(() => _unlocked = ok);
    } catch (_) {
      if (mounted) setState(() => _unlocked = true);
    }
  }

  Future<void> _handleAccountSwitch() async {
    await widget.libraryController
        .setActiveOwner(widget.authController.activeOwnerUid);
    await widget.syncController
        .refreshPendingCount(widget.authController.activeOwnerUid);
    await widget.driveSyncController
        .refreshPendingCount(widget.libraryController.ownerUid);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.settingsController,
        widget.authController,
      ]),
      builder: (context, _) {
        final s = widget.settingsController.settings;
        return MaterialApp(
          title: UtsavBrand.appName,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(s.accent, s.density),
          darkTheme: AppTheme.dark(s.accent, s.density),
          themeMode: s.themeMode,
          home: !_unlocked
              ? Scaffold(
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const UtsavBrandLogo(size: 72, borderRadius: 18),
                        const SizedBox(height: 18),
                        const Text(
                          'Notes by Utsav is Locked',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          icon: const Icon(Icons.lock_open_rounded),
                          label: const Text('Unlock'),
                          onPressed: _authenticateLock,
                        ),
                      ],
                    ),
                  ),
                )
              : !s.hasCompletedOnboarding
                  ? WelcomeScreen(
                      auth: widget.authController,
                      safSync: widget.safSyncController,
                      onContinueOffline: () async {
                        await widget.settingsController
                            .update(s.copyWith(hasCompletedOnboarding: true));
                      },
                      onSignedInWithGoogle: () async {
                        await widget.settingsController.update(s.copyWith(
                          hasCompletedOnboarding: true,
                          cloudConsentGranted: true,
                        ));
                        await _handleAccountSwitch();
                      },
                    )
                  : HomeDashboardScreen(
                      settingsController: widget.settingsController,
                      softKeyboardController: widget.softKeyboardController,
                      safSyncController: widget.safSyncController,
                      wifiSyncController: widget.wifiSyncController,
                      authController: widget.authController,
                      libraryController: widget.libraryController,
                      syncController: widget.syncController,
                      driveSyncController: widget.driveSyncController,
                      backupService: widget.backupService,
                      audioController: widget.audioController,
                      onAccountChanged: _handleAccountSwitch,
                    ),
        );
      },
    );
  }
}
