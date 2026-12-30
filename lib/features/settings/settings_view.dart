import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/branding/app_branding.dart';
import '../../core/models/models.dart';
import '../../core/services/saf_sync_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/soft_keyboard_service.dart';
import '../../core/services/stylus_platform_service.dart';
import '../../core/theme/app_theme.dart';
import '../../firebase_options.dart';
import '../ai/ai_assistant_service.dart';
import '../auth/auth_service.dart';
import '../backup/backup_service.dart';
import '../drive/google_drive_client.dart';
import '../drive/google_drive_sync_service.dart';
import '../math_ocr/recognition_service.dart';
import '../notebooks/notebook_repository.dart';
import '../sync/cloud_sync_service.dart';
import '../updates/github_update_service.dart';
import '../updates/update_dialog.dart';
import '../wifi_sync/wifi_sync_service.dart';

/// Complete Settings & Privacy Control Center covering Account, Appearance,
/// S Pen Writing, Cloud Sync, Backup/Restore, Storage, Security, Optional AI, and About.
class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.settingsController,
    this.softKeyboardController,
    this.safSyncController,
    this.wifiSyncController,
    required this.authController,
    required this.libraryController,
    required this.syncController,
    required this.driveSyncController,
    required this.backupService,
    required this.onAccountChanged,
  });

  final SettingsController settingsController;
  final SoftKeyboardController? softKeyboardController;
  final SafSyncController? safSyncController;
  final WifiSyncController? wifiSyncController;
  final AuthController authController;
  final LibraryController libraryController;
  final CloudSyncController syncController;
  final GoogleDriveSyncController driveSyncController;
  final BackupRestoreService backupService;
  final Future<void> Function() onAccountChanged;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final GitHubUpdateService _updateService = GitHubUpdateService();
  int _localStorageBytes = 0;
  bool _calculatingStorage = true;
  bool _backupBusy = false;
  bool _checkingUpdates = false;
  bool _autoCheckUpdates = true;
  String _updateStatusText = 'Ready to check GitHub Releases';
  bool _hasGitHubToken = false;
  StylusCapabilityInfo _stylusCap = StylusCapabilityInfo.unsupportedFallback;
  bool _inkModelDownloaded = false;
  bool _inkModelChecking = true;
  bool _inkModelBusy = false;
  String? _inkModelError;

  @override
  void initState() {
    super.initState();
    _calculateStorage();
    _loadUpdatePrefs();
    _loadStylusCapabilities();
    _checkInkModelStatus();
  }

  Future<void> _checkInkModelStatus() async {
    setState(() {
      _inkModelChecking = true;
      _inkModelError = null;
    });
    final downloaded =
        await HandwritingRecognitionService.isLanguageModelDownloaded();
    if (mounted) {
      setState(() {
        _inkModelDownloaded = downloaded;
        _inkModelChecking = false;
      });
    }
  }

  Future<void> _downloadInkModel() async {
    if (_inkModelBusy) return;
    setState(() {
      _inkModelBusy = true;
      _inkModelError = null;
    });
    final res = await HandwritingRecognitionService.downloadLanguageModel();
    if (!mounted) return;
    final downloaded = res.success ||
        await HandwritingRecognitionService.isLanguageModelDownloaded();
    if (!mounted) return;
    setState(() {
      _inkModelBusy = false;
      _inkModelDownloaded = downloaded;
      _inkModelError =
          res.success ? null : (res.errorMessage ?? 'Model download failed.');
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'English Digital Ink model downloaded and ready offline.'
              : (_inkModelError ?? 'Could not download offline model.'),
        ),
      ),
    );
  }

  Future<void> _openRecognitionDiagnosticsDialog() async {
    final entries = RecognitionDiagnosticsStore.entries;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Handwriting Recognition Diagnostics'),
        content: SizedBox(
          width: 480,
          height: 320,
          child: entries.isEmpty
              ? const Center(
                  child: Text(
                    'No recognition attempts recorded in this session yet.\n'
                    'Private note text is never logged.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    final ts = e.timestamp.toLocal().toString().substring(11, 19);
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        e.success
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        color: e.success ? Colors.green : Colors.redAccent,
                        size: 20,
                      ),
                      title: Text(
                        '[$ts] ${e.engineName} (${e.durationMs}ms)',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'lang=${e.languageCode} • model=${e.modelStatus} • '
                        'strokes=${e.strokeCount} • pts=${e.pointCount} • '
                        'status=${e.textInsertionStatus}'
                        '${e.errorSummary != null ? "\nerror: ${e.errorSummary}" : ""}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          if (entries.isNotEmpty)
            TextButton(
              onPressed: () {
                RecognitionDiagnosticsStore.clear();
                Navigator.pop(ctx);
              },
              child: const Text('Clear Log'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteInkModel({bool redownload = false}) async {
    if (_inkModelBusy) return;
    setState(() {
      _inkModelBusy = true;
      _inkModelError = null;
    });
    final del = await HandwritingRecognitionService.deleteLanguageModel();
    if (!mounted) return;
    if (!del.success) {
      setState(() {
        _inkModelBusy = false;
        _inkModelError = del.errorMessage ?? 'Could not delete offline model.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_inkModelError!)),
      );
      return;
    }
    setState(() {
      _inkModelDownloaded = false;
      _inkModelBusy = false;
    });
    if (redownload) {
      await _downloadInkModel();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Digital Ink model deleted. Bundled Latin OCR fallback remains active.',
          ),
        ),
      );
    }
  }

  Future<void> _loadStylusCapabilities() async {
    final cap = await StylusPlatformService.getStylusCapabilities();
    if (mounted) setState(() => _stylusCap = cap);
  }

  Future<void> _openRestoreFromDriveDialog() async {
    final drive = widget.driveSyncController;
    if (!drive.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect your Google Drive account first.')),
      );
      return;
    }
    List<DriveFileMeta> backups = [];
    try {
      backups = await drive.listDriveBackups();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not list Google Drive backups: $e')),
        );
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool restoring = false;
        double progress = 0;
        String status = '';
        return StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('Restore Backup from Google Drive'),
            content: SizedBox(
              width: 460,
              height: 300,
              child: restoring
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        LinearProgressIndicator(value: progress),
                        const SizedBox(height: 12),
                        Text(status),
                      ],
                    )
                  : backups.isEmpty
                      ? const Center(
                          child: Text(
                            'No .nbu backups found in Google Drive (Notes by Utsav/Backups) yet.',
                          ),
                        )
                      : ListView.builder(
                          itemCount: backups.length,
                          itemBuilder: (_, i) {
                            final b = backups[i];
                            final kb = (b.sizeBytes / 1024).toStringAsFixed(1);
                            final ts = b.modifiedTime
                                    ?.toLocal()
                                    .toString()
                                    .substring(0, 16) ??
                                'Unknown date';
                            return ListTile(
                              leading: const Icon(Icons.cloud_download_outlined),
                              title: Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('$ts  •  $kb KB'),
                              trailing: FilledButton.tonal(
                                onPressed: () async {
                                  setLocal(() {
                                    restoring = true;
                                    progress = 0.1;
                                    status = 'Starting restore...';
                                  });
                                  try {
                                    final count = await drive.restoreDriveBackup(
                                      backupFile: b,
                                      targetOwnerUid: widget.libraryController.ownerUid,
                                      onProgress: (p, msg) => setLocal(() {
                                        progress = p;
                                        status = msg;
                                      }),
                                    );
                                    await widget.libraryController.refreshAll();
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Restored $count notebook(s) from Google Drive.',
                                          ),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    setLocal(() {
                                      restoring = false;
                                      status = 'Restore failed: $e';
                                    });
                                  }
                                },
                                child: const Text('Restore'),
                              ),
                            );
                          },
                        ),
            ),
            actions: [
              TextButton(
                onPressed: restoring ? null : () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _loadUpdatePrefs() async {
    final auto = await _updateService.isAutoCheckEnabled();
    final token = await _updateService.getStoredGitHubToken();
    if (mounted) {
      setState(() {
        _autoCheckUpdates = auto;
        _hasGitHubToken = token.isNotEmpty;
      });
    }
  }

  Future<void> _checkUpdatesNow() async {
    setState(() {
      _checkingUpdates = true;
      _updateStatusText = 'Checking GitHub Releases over HTTPS...';
    });
    final res = await _updateService.checkForUpdates();
    if (!mounted) return;
    setState(() {
      _checkingUpdates = false;
      _updateStatusText = res.statusMessage;
    });
    if (res.hasUpdate && res.latestRelease != null) {
      await UpdateAvailableDialog.show(
        context,
        updateService: _updateService,
        currentVersion: res.currentVersion,
        release: res.latestRelease!,
      );
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.statusMessage)));
    }
  }

  Future<void> _configureGitHubTokenDialog() async {
    final current = await _updateService.getStoredGitHubToken();
    if (!mounted) return;
    final ctrl = TextEditingController(text: current);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('GitHub Read-Only Token (Private Repo)'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Public GitHub Releases work automatically with zero token. '
                'An optional fine-grained GitHub token ("Contents: Read-only") is only '
                'needed if your repository is private or you want higher GitHub API rate limits. '
                'Any token is stored locally on your device and never bundled in the APK.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'GitHub Fine-Grained Token (optional)',
                  hintText: 'github_pat_...',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              ctrl.clear();
              Navigator.pop(ctx, true);
            },
            child: const Text('Clear Token'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _updateService.setStoredGitHubToken(ctrl.text);
      await _loadUpdatePrefs();
    }
  }

  Future<void> _calculateStorage() async {
    setState(() => _calculatingStorage = true);
    int total = 0;
    try {
      final docs = await getApplicationDocumentsDirectory();
      if (docs.existsSync()) {
        await for (final entity in docs.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            total += await entity.length();
          }
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _localStorageBytes = total;
        _calculatingStorage = false;
      });
    }
  }

  Future<void> _clearTempCache() async {
    try {
      final tmp = await getTemporaryDirectory();
      if (tmp.existsSync()) {
        await for (final entity in tmp.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Temporary cache cleared.')),
        );
      }
      await _calculateStorage();
    } catch (_) {}
  }

  Future<void> _promptMergeLocalIntoCloud() async {
    final count = await widget.libraryController.db.countLocalOfflineNotebooks();
    if (count == 0 || !mounted) return;
    final merge = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Merge Local Offline Notebooks?'),
        content: Text(
          'You have $count local offline notebook(s) on this tablet. '
          'Would you like to merge them into ${widget.authController.account.email} '
          'so they synchronize across your Android devices?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Local Separate'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Merge into Cloud Account'),
          ),
        ],
      ),
    );
    if (merge == true) {
      await widget.libraryController.db
          .mergeLocalDataToAccount(widget.authController.activeOwnerUid);
      await widget.libraryController.refreshAll();
    }
  }

  Future<void> _runBackup({bool shareAfter = false}) async {
    setState(() => _backupBusy = true);
    try {
      final s = widget.settingsController.settings;
      final rec = await widget.backupService.createFullBackup(
        ownerUid: widget.libraryController.ownerUid,
        uploadToCloud: widget.authController.isSignedIn && s.cloudConsentGranted,
      );
      await widget.libraryController.refreshAll();
      await _calculateStorage();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Verified backup created (${rec.notebookCount} notebooks, ${(rec.sizeBytes / 1024).toStringAsFixed(1)} KB).',
          ),
        ),
      );
      if (shareAfter) {
        await Share.shareXFiles([XFile(rec.filePath)], text: 'Notes by Utsav Backup (.nbu)');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Backup failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _restoreBackupFromFile() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    if (picked == null || picked.files.single.path == null) return;
    final path = picked.files.single.path!;
    final check = await widget.backupService.validateBackupFile(path);
    if (!mounted) return;
    if (!check.isValid) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Invalid backup: ${check.message}')));
      return;
    }
    final restored = await widget.backupService.restoreBackup(
      filePath: path,
      targetOwnerUid: widget.libraryController.ownerUid,
    );
    await widget.libraryController.refreshAll();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restored $restored notebook(s) cleanly from verified backup.')),
      );
    }
  }

  Future<void> _configureAiDialog() async {
    final s = widget.settingsController.settings;
    final urlCtrl = TextEditingController(text: s.aiEndpointUrl);
    final modelCtrl = TextEditingController(text: s.aiModelName);
    final keyCtrl = TextEditingController(text: s.aiApiKey);
    bool enabled = s.aiAssistantEnabled;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Optional AI Assistant Configuration'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AiAssistantService.privacyAndCostNotice,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable Optional AI Assistant'),
                    value: enabled,
                    onChanged: (v) => setLocal(() => enabled = v),
                  ),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'OpenAI-Compatible Endpoint URL',
                      hintText: 'https://api.openai.com/v1/chat/completions',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: modelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Model Name',
                      hintText: 'gpt-4o-mini',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: keyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Your Personal API Key (stored locally only)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved == true) {
      await widget.settingsController.update(s.copyWith(
        aiAssistantEnabled: enabled,
        aiEndpointUrl: urlCtrl.text.trim(),
        aiModelName: modelCtrl.text.trim(),
        aiApiKey: keyCtrl.text.trim(),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.settingsController,
        widget.authController,
        widget.syncController,
        widget.driveSyncController,
        widget.libraryController,
      ]),
      builder: (context, _) {
        final s = widget.settingsController.settings;
        final auth = widget.authController;
        final sync = widget.syncController;
        final drive = widget.driveSyncController;
        final lib = widget.libraryController;

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Settings',
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),

            // 1. ACCOUNT
            _sectionTitle('ACCOUNT'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 24,
                        backgroundImage: auth.account.photoUrl != null
                            ? NetworkImage(auth.account.photoUrl!)
                            : null,
                        child: auth.account.photoUrl == null
                            ? Icon(auth.isSignedIn ? Icons.person : Icons.offline_pin)
                            : null,
                      ),
                      title: Text(auth.account.displayName,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(auth.account.email),
                      trailing: Chip(
                        label: Text(auth.isSignedIn ? 'Google Connected' : 'Offline Mode'),
                      ),
                    ),
                    if (!FirebaseBootstrap.isConfigured)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          FirebaseBootstrap.statusMessage,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.tertiary,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    if (auth.lastError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          auth.lastError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (!auth.isSignedIn)
                          FilledButton.icon(
                            icon: const Icon(Icons.login_rounded),
                            label: const Text('Sign in with Google'),
                            onPressed: auth.isBusy
                                ? null
                                : () async {
                                    final ok = await auth.signInWithGoogle();
                                    if (ok) {
                                      await widget.onAccountChanged();
                                      await _promptMergeLocalIntoCloud();
                                    }
                                  },
                          )
                        else ...[
                          OutlinedButton.icon(
                            icon: const Icon(Icons.switch_account_outlined),
                            label: const Text('Switch Google Account'),
                            onPressed: auth.isBusy
                                ? null
                                : () async {
                                    final ok = await auth.signInWithGoogle(
                                        switchAccount: true);
                                    if (ok) await widget.onAccountChanged();
                                  },
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.logout_rounded),
                            label: const Text('Sign Out (Keep Local Notes)'),
                            onPressed: auth.isBusy
                                ? null
                                : () async {
                                    await auth.signOut();
                                    await widget.onAccountChanged();
                                  },
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 2. APPEARANCE
            _sectionTitle('APPEARANCE'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                        ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                        ButtonSegment(value: ThemeMode.system, label: Text('System')),
                      ],
                      selected: {s.themeMode},
                      onSelectionChanged: (v) =>
                          widget.settingsController.update(s.copyWith(themeMode: v.first)),
                    ),
                    const SizedBox(height: 14),
                    const Text('Accent Color', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        for (final a in BrandAccent.values)
                          ChoiceChip(
                            avatar: CircleAvatar(backgroundColor: a.color, radius: 8),
                            label: Text(a.label),
                            selected: s.accent == a,
                            onSelected: (_) =>
                                widget.settingsController.update(s.copyWith(accent: a)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<UiDensity>(
                      value: s.density,
                      decoration: const InputDecoration(labelText: 'Interface Density'),
                      items: UiDensity.values
                          .map((d) => DropdownMenuItem(value: d, child: Text(d.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController.update(s.copyWith(density: v));
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 3. WRITING & S PEN
            _sectionTitle('WRITING & S PEN'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    DropdownButtonFormField<PenType>(
                      value: s.defaultPenType,
                      decoration: const InputDecoration(labelText: 'Default Pen'),
                      items: PenType.values
                          .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController.update(s.copyWith(defaultPenType: v));
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<PaperType>(
                      value: s.defaultPaperType,
                      decoration: const InputDecoration(labelText: 'Default Paper Type'),
                      items: PaperType.values
                          .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController.update(s.copyWith(defaultPaperType: v));
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<ToolbarPosition>(
                      value: s.toolbarPosition,
                      decoration: const InputDecoration(labelText: 'Toolbar Location'),
                      items: ToolbarPosition.values
                          .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController.update(s.copyWith(toolbarPosition: v));
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<WritingHand>(
                      value: s.writingHand,
                      decoration: const InputDecoration(labelText: 'Preferred Writing Hand'),
                      items: WritingHand.values
                          .map((h) => DropdownMenuItem(value: h, child: Text(h.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController.update(s.copyWith(writingHand: v));
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('One-Finger Pan Only (S Pen Draws)'),
                      subtitle: const Text(
                        'ON: 1 finger pans the page and S Pen draws/erases. OFF: Both S Pen and 1 finger draw.',
                      ),
                      value: s.palmRejectionStylusOnly,
                      onChanged: (v) => widget.settingsController
                          .update(s.copyWith(palmRejectionStylusOnly: v)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Suppress On-Screen Soft Keyboard (S Pen Lock)'),
                      subtitle: const Text(
                        'Prevent the Android soft keyboard from popping up when detaching or folding a physical keyboard',
                      ),
                      value: s.softKeyboardSuppressed,
                      onChanged: (v) async {
                        if (widget.softKeyboardController != null) {
                          await widget.softKeyboardController!.setSuppressed(v);
                        } else {
                          await widget.settingsController
                              .update(s.copyWith(softKeyboardSuppressed: v));
                        }
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Hold-to-Snap Straight Lines & Shapes'),
                      value: s.autoShapeHoldEnabled,
                      onChanged: (v) => widget.settingsController
                          .update(s.copyWith(autoShapeHoldEnabled: v)),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<SPenDoublePressAction>(
                      value: s.sPenDoublePressAction,
                      decoration: const InputDecoration(
                        labelText: 'S Pen Double-Press Action',
                      ),
                      items: SPenDoublePressAction.values
                          .map((a) => DropdownMenuItem(value: a, child: Text(a.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController
                              .update(s.copyWith(sPenDoublePressAction: v));
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            _stylusCap.supportsStylusSideButton
                                ? Icons.draw_outlined
                                : Icons.info_outline_rounded,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _stylusCap.capabilitySummary,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _settingSlider(
                      'Default Thickness (${s.defaultPenThickness.toStringAsFixed(1)}px)',
                      s.defaultPenThickness,
                      1.0,
                      10.0,
                      (v) => widget.settingsController
                          .update(s.copyWith(defaultPenThickness: v)),
                    ),
                    _settingSlider(
                      'Pressure Sensitivity (${(s.pressureSensitivity * 100).round()}%)',
                      s.pressureSensitivity,
                      0.0,
                      1.0,
                      (v) => widget.settingsController
                          .update(s.copyWith(pressureSensitivity: v)),
                    ),
                    _settingSlider(
                      'Handwriting Smoothing (${(s.smoothing * 100).round()}%)',
                      s.smoothing,
                      0.0,
                      1.0,
                      (v) => widget.settingsController
                          .update(s.copyWith(smoothing: v)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 3B. HANDWRITING RECOGNITION (OFFLINE MODEL) & BUNDLED FONTS
            _sectionTitle('HANDWRITING RECOGNITION (OFFLINE MODEL)'),
            Card(
              key: const ValueKey('settings_offline_ink_model_card'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: _inkModelDownloaded
                            ? Colors.green.withValues(alpha: 0.16)
                            : Theme.of(context).colorScheme.surfaceContainerHighest,
                        child: Icon(
                          _inkModelDownloaded
                              ? Icons.check_circle_rounded
                              : Icons.translate_rounded,
                          color: _inkModelDownloaded ? Colors.green.shade700 : null,
                        ),
                      ),
                      title: const Text(
                        'Handwriting Recognition (Offline Model)',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        _inkModelChecking
                            ? 'Checking English (en) Digital Ink model status...'
                            : _inkModelBusy
                                ? 'Downloading English (en) Digital Ink model (~20 MB)...'
                                : _inkModelDownloaded
                                    ? 'Primary ML Kit Digital Ink (en) is installed for high-accuracy cursive recognition. Bundled Latin OCR is also ready as fallback.'
                                    : 'Bundled Latin OCR works offline right now. Download the optional ~20 MB Digital Ink (en) model for highest S Pen cursive accuracy.',
                      ),
                      trailing: Chip(
                        label: Text(
                          _inkModelBusy
                              ? 'Downloading...'
                              : _inkModelDownloaded
                                  ? 'Ready Offline'
                                  : 'Not Downloaded',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        backgroundColor: _inkModelDownloaded
                            ? Colors.green.withValues(alpha: 0.14)
                            : null,
                      ),
                    ),
                    if (_inkModelBusy || _inkModelChecking) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                      const SizedBox(height: 10),
                    ],
                    if (_inkModelError != null) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          _inkModelError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (!_inkModelDownloaded)
                          FilledButton.icon(
                            key: const ValueKey('settings_download_ink_model_btn'),
                            icon: const Icon(Icons.download_rounded),
                            label: const Text('Download English Model (~20 MB)'),
                            onPressed: (_inkModelBusy || _inkModelChecking)
                                ? null
                                : _downloadInkModel,
                          )
                        else ...[
                          OutlinedButton.icon(
                            key: const ValueKey('settings_redownload_ink_model_btn'),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Re-download'),
                            onPressed: _inkModelBusy
                                ? null
                                : () => _deleteInkModel(redownload: true),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('settings_delete_ink_model_btn'),
                            icon: const Icon(Icons.delete_outline_rounded, size: 18),
                            label: const Text('Delete'),
                            onPressed: _inkModelBusy
                                ? null
                                : () => _deleteInkModel(redownload: false),
                          ),
                        ],
                        TextButton.icon(
                          key: const ValueKey('settings_recognition_diagnostics_btn'),
                          icon: const Icon(Icons.bug_report_outlined, size: 18),
                          label: const Text('Diagnostics'),
                          onPressed: _openRecognitionDiagnosticsDialog,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('settings_conversion_font_dropdown'),
                      value: BundledConversionFonts.all
                              .any((f) => f.family == s.defaultConversionFont)
                          ? s.defaultConversionFont
                          : BundledConversionFonts.inter,
                      decoration: const InputDecoration(
                        labelText: 'Default Converted Text Font',
                      ),
                      items: BundledConversionFonts.all
                          .map((f) => DropdownMenuItem(
                                value: f.family,
                                child: Text(
                                  f.label,
                                  style: TextStyle(fontFamily: f.family),
                                ),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController
                              .update(s.copyWith(defaultConversionFont: v));
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 4. SYNC FOLDER (ANDROID SAF — PERSISTENT FOLDER MIRROR)
            if (widget.safSyncController != null) ...[
              _sectionTitle('SYNC FOLDER (ANDROID SAF)'),
              AnimatedBuilder(
                animation: widget.safSyncController!,
                builder: (context, _) {
                  final saf = widget.safSyncController!;
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              child: Icon(
                                saf.isConfigured
                                    ? (saf.permissionRevoked
                                        ? Icons.warning_amber_rounded
                                        : Icons.folder_special_outlined)
                                    : Icons.folder_off_outlined,
                              ),
                            ),
                            title: Text(
                              saf.isConfigured
                                  ? '${saf.folderName} (${saf.provider?.label ?? "Synced Folder"})'
                                  : 'No Sync Folder Selected (Local Storage Only)',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              saf.isConfigured
                                  ? (saf.permissionRevoked
                                      ? 'Permission revoked — tap Re-pick Folder to restore automatic mirroring.'
                                      : 'Notes mirror automatically on create, edit, and delete.\nURI: ${saf.folderUri}')
                                  : 'Pick a local folder (e.g., Documents/NotesSync) and link it in FolderSync, Autosync, or Syncthing for automatic Google Drive / OneDrive sync.',
                            ),
                          ),
                          if (saf.lastError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              saf.lastError!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                key: const ValueKey('settings_pick_saf_folder_btn'),
                                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                                label: Text(
                                  saf.permissionRevoked
                                      ? 'Re-pick Folder'
                                      : (saf.isConfigured
                                          ? 'Change Sync Folder'
                                          : 'Choose Sync Folder'),
                                ),
                                onPressed: saf.isBusy
                                    ? null
                                    : () async {
                                        final grant = await saf.pickSyncFolder(
                                          saf.provider ?? SyncFolderProvider.localSynced,
                                        );
                                        if (grant != null && context.mounted) {
                                          final count = await saf.syncAllNotebooks(
                                            widget.libraryController.db,
                                            widget.libraryController.ownerUid,
                                          );
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Connected "${grant.displayName}" and mirrored $count notebook(s).',
                                                ),
                                              ),
                                            );
                                          }
                                        }
                                      },
                              ),
                              if (saf.isConfigured) ...[
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.sync_rounded, size: 18),
                                  label: const Text('Mirror All Notes Now'),
                                  onPressed: saf.isBusy
                                      ? null
                                      : () async {
                                          final count = await saf.syncAllNotebooks(
                                            widget.libraryController.db,
                                            widget.libraryController.ownerUid,
                                          );
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  saf.permissionRevoked
                                                      ? 'Folder permission revoked — please tap Re-pick Folder.'
                                                      : 'Mirrored $count notebook(s) to ${saf.folderName}.',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                ),
                                TextButton.icon(
                                  icon: const Icon(Icons.link_off_rounded, size: 18),
                                  label: const Text('Disconnect'),
                                  onPressed: saf.isBusy
                                      ? null
                                      : () => saf.disconnectFolder(),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
            ],

            // 4b. LOCAL WI-FI AUTO-SYNC (ZERO CLOUD / ZERO LOGIN)
            if (widget.wifiSyncController != null) ...[
              _sectionTitle('LOCAL WI-FI SYNC (ZERO CLOUD)'),
              AnimatedBuilder(
                animation: widget.wifiSyncController!,
                builder: (context, _) {
                  final wifi = widget.wifiSyncController!;
                  final pin = wifi.activePairingPin;
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              child: Icon(
                                wifi.status == WifiSyncStatus.syncing
                                    ? Icons.sync_rounded
                                    : Icons.wifi_tethering_rounded,
                              ),
                            ),
                            title: Text(
                              'Wi-Fi Sync: ${wifi.status.label}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              wifi.lastSyncedAt != null
                                  ? 'Last synced: ${wifi.lastSyncedAt!.toLocal().toString().substring(0, 16)}  •  Paired: ${wifi.trustedPeers.length}'
                                  : 'Service: _notesbyutsav._tcp  •  Paired devices: ${wifi.trustedPeers.length}',
                            ),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Auto-Sync on Wi-Fi'),
                            subtitle: const Text(
                              'Quietly delta-sync changed notes when a paired device is on the same Wi-Fi',
                            ),
                            value: s.wifiAutoSyncEnabled,
                            onChanged: (v) => widget.settingsController
                                .update(s.copyWith(wifiAutoSyncEnabled: v)),
                          ),
                          if (pin != null) ...[
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primaryContainer
                                    .withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'One-Time Pairing PIN (valid 5 min): $pin',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ),
                          ],
                          if (wifi.lastError != null) ...[
                            Text(
                              wifi.lastError!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                key: const ValueKey('wifi_sync_now_btn'),
                                icon: const Icon(Icons.sync_rounded, size: 18),
                                label: const Text('Sync Now'),
                                onPressed: () async {
                                  final n = await wifi.syncNow();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          n > 0
                                              ? 'Wi-Fi sync merged $n change(s).'
                                              : 'Wi-Fi sync checked — everything is up to date.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.pin_outlined, size: 18),
                                label: const Text('Generate Pairing PIN'),
                                onPressed: () => wifi.generatePairingPin(),
                              ),
                            ],
                          ),
                          if (wifi.discoveredPeers.isNotEmpty) ...[
                            const Divider(height: 22),
                            const Text(
                              'Nearby Devices on Wi-Fi',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            for (final peer in wifi.discoveredPeers)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.tablet_android_rounded),
                                title: Text(peer.deviceName),
                                subtitle: Text('${peer.host}:${peer.port} • v${peer.appVersion}'),
                                trailing: wifi.isPeerTrusted(peer.deviceId)
                                    ? const Chip(label: Text('Paired'))
                                    : FilledButton.tonal(
                                        onPressed: () async {
                                          final ctrl = TextEditingController();
                                          final pinInput = await showDialog<String>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: Text('Pair with ${peer.deviceName}'),
                                              content: TextField(
                                                controller: ctrl,
                                                keyboardType: TextInputType.number,
                                                maxLength: 4,
                                                decoration: const InputDecoration(
                                                  labelText: 'Enter 4-digit PIN shown on peer',
                                                ),
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx),
                                                  child: const Text('Cancel'),
                                                ),
                                                FilledButton(
                                                  onPressed: () =>
                                                      Navigator.pop(ctx, ctrl.text),
                                                  child: const Text('Pair'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (pinInput != null && pinInput.trim().length == 4) {
                                            final ok = await wifi.pairWithPeer(peer, pinInput);
                                            if (ok) await wifi.syncWithPeer(peer);
                                          }
                                        },
                                        child: const Text('Pair'),
                                      ),
                              ),
                          ],
                          if (wifi.trustedPeers.isNotEmpty) ...[
                            const Divider(height: 22),
                            const Text(
                              'Paired Devices',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            for (final tp in wifi.trustedPeers)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.verified_user_outlined),
                                title: Text(tp.deviceName),
                                trailing: TextButton(
                                  onPressed: () => wifi.unpairPeer(tp.deviceId),
                                  child: const Text('Unpair'),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
            ],

            // 5. CLOUD BACKUP & SYNC (GOOGLE DRIVE — LOCAL-FIRST)
            _sectionTitle('CLOUD BACKUP & SYNC (GOOGLE DRIVE)'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundImage: drive.connectedAccount?.photoUrl != null
                            ? NetworkImage(drive.connectedAccount!.photoUrl!)
                            : null,
                        child: drive.connectedAccount?.photoUrl == null
                            ? Icon(drive.isConnected
                                ? Icons.add_to_drive_rounded
                                : Icons.cloud_off_outlined)
                            : null,
                      ),
                      title: Text(
                        drive.isConnected
                            ? drive.connectedAccount!.email
                            : 'Google Drive Not Connected',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'Status: ${drive.badgeState.label}  •  ${drive.statusDetail}',
                      ),
                      trailing: Chip(
                        label: Text(drive.badgeState.label),
                      ),
                    ),
                    if (drive.storageQuota != null &&
                        drive.storageQuota!.limitBytes > 0) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(
                              value: (drive.storageQuota!.usageBytes /
                                      drive.storageQuota!.limitBytes)
                                  .clamp(0.0, 1.0),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Google Drive Storage: ${drive.storageQuota!.usedGb.toStringAsFixed(2)} GB used of ${drive.storageQuota!.limitGb.toStringAsFixed(1)} GB (${drive.storageQuota!.availableGb.toStringAsFixed(2)} GB free)',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (!drive.isConnected)
                          FilledButton.icon(
                            icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                            label: const Text('Connect Google Drive'),
                            onPressed: () async {
                              final ok = await drive.connectGoogleDrive();
                              if (ok && mounted) {
                                await widget.settingsController.update(
                                  s.copyWith(googleDriveSyncEnabled: true),
                                );
                              }
                            },
                          )
                        else
                          OutlinedButton.icon(
                            icon: const Icon(Icons.link_off_rounded, size: 18),
                            label: const Text('Disconnect Google Drive'),
                            onPressed: drive.disconnectGoogleDrive,
                          ),
                        FilledButton.tonalIcon(
                          icon: drive.isSyncing
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.sync_rounded, size: 18),
                          label: const Text('Sync Now'),
                          onPressed: (!drive.isConnected || drive.isSyncing)
                              ? null
                              : () async {
                                  final res = await drive.syncNow(
                                    ownerUid: lib.ownerUid,
                                  );
                                  await lib.refreshAll();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(res.message)),
                                    );
                                  }
                                },
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                          label: const Text('Backup to Drive'),
                          onPressed: (!drive.isConnected || _backupBusy)
                              ? null
                              : () async {
                                  setState(() => _backupBusy = true);
                                  try {
                                    final rec = await drive.createAndUploadDriveBackup(
                                      ownerUid: lib.ownerUid,
                                    );
                                    await lib.refreshAll();
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Verified backup uploaded to Notes by Utsav/Backups (${rec.notebookCount} notebooks).',
                                          ),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Drive backup failed: $e')),
                                      );
                                    }
                                  } finally {
                                    if (mounted) setState(() => _backupBusy = false);
                                  }
                                },
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.cloud_download_outlined, size: 18),
                          label: const Text('Restore Backup'),
                          onPressed:
                              drive.isConnected ? _openRestoreFromDriveDialog : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Automatic Google Drive Synchronization'),
                      subtitle: Text(
                        'Last successful sync: ${drive.lastSuccessfulSync?.toLocal().toString().substring(0, 16) ?? "Never"}  •  Uses minimal drive.file scope (Notes by Utsav folder only)',
                      ),
                      value: s.googleDriveSyncEnabled,
                      onChanged: (v) => widget.settingsController
                          .update(s.copyWith(googleDriveSyncEnabled: v)),
                    ),
                    if (lib.conflicts.isNotEmpty) ...[
                      const Divider(),
                      Text(
                        'Sync Conflicts (${lib.conflicts.length}) — Choose How to Resolve',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      for (final c in lib.conflicts)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(c.title),
                          subtitle: const Text(
                              'Concurrent edit detected on two devices — nothing was overwritten'),
                          trailing: Wrap(
                            spacing: 6,
                            children: [
                              TextButton(
                                onPressed: () async {
                                  await drive.resolveConflict(c, resolution: 'local');
                                  await lib.refreshAll();
                                },
                                child: const Text('Keep Local'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  await drive.resolveConflict(c, resolution: 'remote');
                                  await lib.refreshAll();
                                },
                                child: const Text('Use Drive'),
                              ),
                              FilledButton.tonal(
                                onPressed: () async {
                                  await drive.resolveConflict(c, resolution: 'both');
                                  await lib.refreshAll();
                                },
                                child: const Text('Keep Both'),
                              ),
                            ],
                          ),
                        ),
                    ],
                    const Divider(height: 24),
                    DropdownButtonFormField<BackupFrequency>(
                      value: s.backupFrequency,
                      decoration: const InputDecoration(
                          labelText: 'Local Backup Schedule'),
                      items: BackupFrequency.values
                          .map((f) => DropdownMenuItem(value: f, child: Text(f.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          widget.settingsController
                              .update(s.copyWith(backupFrequency: v));
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          icon: const Icon(Icons.backup_outlined),
                          label: Text(_backupBusy
                              ? 'Backing up...'
                              : 'Create Local Backup (.nbu)'),
                          onPressed: _backupBusy ? null : () => _runBackup(),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.file_upload_outlined),
                          label: const Text('Export All Notes (.nbu)'),
                          onPressed: _backupBusy
                              ? null
                              : () => _runBackup(shareAfter: true),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.restore_outlined),
                          label: const Text('Restore Local .nbu File'),
                          onPressed:
                              _backupBusy ? null : _restoreBackupFromFile,
                        ),
                      ],
                    ),
                    if (lib.backups.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Verified Backups: ${lib.backups.length} (Latest: ${lib.backups.first.createdAt.toLocal().toString().substring(0, 16)})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 5. STORAGE, SECURITY & OPTIONAL AI
            _sectionTitle('STORAGE, SECURITY & OPTIONAL AI'),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.storage_outlined),
                    title: const Text('Local Storage Usage'),
                    subtitle: Text(_calculatingStorage
                        ? 'Calculating...'
                        : '${(_localStorageBytes / (1024 * 1024)).toStringAsFixed(2)} MB stored on this device'),
                    trailing: TextButton(
                      onPressed: _clearTempCache,
                      child: const Text('Clear Cache'),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.fingerprint_rounded),
                    title: const Text('Biometric / Device App Lock'),
                    subtitle: const Text('Require device authentication when opening Notes by Utsav'),
                    value: s.appLockEnabled,
                    onChanged: (v) async {
                      if (v) {
                        final localAuth = LocalAuthentication();
                        final canCheck = await localAuth.canCheckBiometrics ||
                            await localAuth.isDeviceSupported();
                        if (!canCheck && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Device lock screen security is not configured on this device.'),
                            ),
                          );
                          return;
                        }
                      }
                      await widget.settingsController
                          .update(s.copyWith(appLockEnabled: v));
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: const Text('Optional AI Assistant'),
                    subtitle: Text(s.aiAssistantEnabled
                        ? 'Enabled (user-configured external endpoint)'
                        : 'Disabled — app works 100% offline without AI'),
                    trailing: TextButton(
                      onPressed: _configureAiDialog,
                      child: const Text('Configure'),
                    ),
                  ),
                  const Divider(height: 1),
                  const ListTile(
                    leading: Icon(Icons.privacy_tip_outlined),
                    title: Text('Data Transparency'),
                    subtitle: Text(
                      'When cloud sync is enabled, your notebooks, strokes, planners, and attached PDFs '
                      'are stored in your private Firebase Firestore & Cloud Storage space under '
                      'users/{yourUid} protected by strict per-user Security Rules (encrypted in transit '
                      'and at rest by Google Cloud; not end-to-end encrypted).',
                    ),
                  ),
                  if (auth.isSignedIn) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.delete_forever_outlined, color: Colors.red),
                      title: const Text('Delete Cloud Data & Account',
                          style: TextStyle(color: Colors.red)),
                      subtitle: const Text('Permanently erase cloud notebooks for this account'),
                      onTap: () async {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Delete Cloud Data?'),
                            content: const Text(
                              'This permanently removes all synced notebooks from your Firebase account. '
                              'Export a local .nbu backup first if you want to keep a copy.',
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel')),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Delete Cloud Data'),
                              ),
                            ],
                          ),
                        );
                        if (confirm == true) {
                          await sync.deleteAllCloudDataForAccount(auth.activeOwnerUid);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Cloud data deleted for this account.')),
                            );
                          }
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // 6. APP UPDATES (GITHUB RELEASES)
            _sectionTitle('APP UPDATES (GITHUB RELEASES)'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Check for Updates on Launch'),
                      subtitle: Text(_updateStatusText),
                      value: _autoCheckUpdates,
                      onChanged: (v) async {
                        await _updateService.setAutoCheckEnabled(v);
                        if (mounted) setState(() => _autoCheckUpdates = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          icon: _checkingUpdates
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.system_update_rounded, size: 18),
                          label: Text(
                              _checkingUpdates ? 'Checking...' : 'Check for Updates'),
                          onPressed: _checkingUpdates ? null : _checkUpdatesNow,
                        ),
                        OutlinedButton.icon(
                          icon: Icon(
                            _hasGitHubToken ? Icons.vpn_key_rounded : Icons.key_outlined,
                            size: 18,
                          ),
                          label: Text(_hasGitHubToken
                              ? 'Update Private Repo Token'
                              : 'Configure Private Repo Token'),
                          onPressed: _configureGitHubTokenDialog,
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Open GitHub Releases'),
                          onPressed: _updateService.openReleasesInBrowser,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 7. ABOUT
            _sectionTitle('ABOUT'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const UtsavBrandLogo(size: 54, borderRadius: 14),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            UtsavBrand.appName,
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                          ),
                          const Text(
                            'Version ${UtsavBrand.appVersion}  •  Developer: ${UtsavBrand.developerName}',
                          ),
                          Text(
                            UtsavBrand.repositoryUrl,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 36),
          ],
        );
      },
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.0,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _settingSlider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(width: 220, child: Text(label, style: const TextStyle(fontSize: 13))),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
