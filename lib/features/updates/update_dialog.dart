import 'package:flutter/material.dart';
import 'github_update_service.dart';

/// Clean Material 3 Update Dialog showing current version, available version,
/// release notes, HTTPS download progress, SHA-256 + signing verification, and
/// Android package installation permission guidance.
class UpdateAvailableDialog extends StatefulWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.updateService,
    required this.currentVersion,
    required this.release,
  });

  final GitHubUpdateService updateService;
  final SemanticVersion currentVersion;
  final ReleaseInfo release;

  static Future<void> show(
    BuildContext context, {
    required GitHubUpdateService updateService,
    required SemanticVersion currentVersion,
    required ReleaseInfo release,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateAvailableDialog(
        updateService: updateService,
        currentVersion: currentVersion,
        release: release,
      ),
    );
  }

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  bool _downloading = false;
  bool _needsInstallPermission = false;
  double? _progress;
  String _stageMessage = '';
  String? _errorMessage;
  String? _verifiedApkPath;

  Future<void> _startUpdateFlow() async {
    setState(() {
      _downloading = true;
      _errorMessage = null;
      _needsInstallPermission = false;
      _stageMessage = 'Connecting over HTTPS...';
    });

    try {
      final apkFile = await widget.updateService.downloadAndVerifyApk(
        release: widget.release,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _progress = p.fraction;
            final mbDone = (p.receivedBytes / (1024 * 1024)).toStringAsFixed(1);
            final mbTotal = p.totalBytes > 0
                ? ' / ${(p.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
                : '';
            _stageMessage = '${p.stage} ($mbDone$mbTotal)';
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _stageMessage = 'Verifying Android signing certificate compatibility...';
        _progress = null;
      });

      final compat =
          await widget.updateService.verifyApkSigningCompatibility(apkFile.path);
      if (compat['compatible'] != true) {
        if (apkFile.existsSync()) await apkFile.delete();
        throw StateError(
          compat['reason']?.toString() ?? 'APK compatibility check failed.',
        );
      }

      _verifiedApkPath = apkFile.path;
      await _launchInstallerOrAskPermission();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _errorMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _launchInstallerOrAskPermission() async {
    final path = _verifiedApkPath;
    if (path == null) return;
    final canInstall = await widget.updateService.canRequestPackageInstalls();
    if (!canInstall) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _needsInstallPermission = true;
        _stageMessage =
            'Enable "Allow from this source" for Notes by Utsav in Android Settings, then tap Install Verified APK.';
      });
      return;
    }

    final launched = await widget.updateService.launchSystemApkInstaller(path);
    if (!mounted) return;
    if (launched) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _downloading = false;
        _errorMessage =
            'Could not open Android package installer. You can also download the release in your browser.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.system_update_rounded, color: scheme.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('Update Available')),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(label: Text('Current: v${widget.currentVersion}')),
                  Chip(
                    backgroundColor: scheme.primaryContainer,
                    label: Text(
                      'New: v${widget.release.version}',
                      style: TextStyle(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Release Notes',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 200),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    widget.release.releaseNotes,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Your notebooks, S Pen ink, backups, and settings remain untouched during updates.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (_downloading) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 6),
                Text(_stageMessage, style: const TextStyle(fontSize: 12.5)),
              ],
              if (_needsInstallPermission) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _stageMessage,
                    style: TextStyle(
                      color: scheme.onTertiaryContainer,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: TextStyle(
                      color: scheme.onErrorContainer,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _downloading
              ? null
              : () async {
                  await widget.updateService
                      .dismissReleaseTag(widget.release.tagName);
                  if (context.mounted) Navigator.of(context).pop();
                },
          child: const Text('Later'),
        ),
        if (_needsInstallPermission) ...[
          OutlinedButton(
            onPressed: widget.updateService.openUnknownSourcesSettings,
            child: const Text('Open Android Settings'),
          ),
          FilledButton(
            onPressed: _launchInstallerOrAskPermission,
            child: const Text('Install Verified APK'),
          ),
        ] else
          FilledButton.icon(
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(_downloading ? 'Updating...' : 'Update Now'),
            onPressed: _downloading ? null : _startUpdateFlow,
          ),
      ],
    );
  }
}
