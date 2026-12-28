import 'package:flutter/material.dart';
import '../../core/branding/app_branding.dart';
import '../../core/services/saf_sync_service.dart';
import 'auth_service.dart';

/// First-launch Welcome & Sync Folder Setup screen (v2.0.0).
///
/// Lets the user choose where to save/sync their notes using Android's
/// Storage Access Framework (SAF) persistent folder grant:
/// 1. Google Drive
/// 2. OneDrive
/// 3. Local / Synced Folder (Syncthing, FolderSync, Autosync)
/// Plus a clear "Skip / Use Local Storage" option so users are never blocked.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.auth,
    this.safSync,
    required this.onContinueOffline,
    required this.onSignedInWithGoogle,
  });

  final AuthController auth;
  final SafSyncController? safSync;
  final VoidCallback onContinueOffline;
  final VoidCallback onSignedInWithGoogle;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  SyncFolderProvider? _highlightedProvider;

  Future<void> _selectProvider(SyncFolderProvider provider) async {
    setState(() => _highlightedProvider = provider);
    final saf = widget.safSync;
    if (saf == null) return;
    await saf.pickSyncFolder(provider);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final saf = widget.safSync;
    final listenable = saf != null
        ? Listenable.merge([widget.auth, saf])
        : widget.auth;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: AnimatedBuilder(
                    animation: listenable,
                    builder: (context, _) {
                      final hasFolder = saf?.isConfigured == true;
                      final showCloudTip =
                          _highlightedProvider == SyncFolderProvider.googleDrive ||
                              _highlightedProvider == SyncFolderProvider.oneDrive;

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const UtsavBrandLogo(size: 76, borderRadius: 20),
                          const SizedBox(height: 18),
                          Text(
                            'Welcome to Notes by Utsav',
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Choose where to mirror and sync your notes. Your notebooks always '
                            'save locally first for instant S Pen writing.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  height: 1.45,
                                ),
                          ),
                          const SizedBox(height: 22),

                          // Three clear Sync Folder choices
                          _syncOptionTile(
                            key: const ValueKey('welcome_sync_gdrive'),
                            icon: Icons.add_to_drive_rounded,
                            title: 'Google Drive',
                            subtitle:
                                'Pick a Drive folder if available, or sync via FolderSync / Autosync',
                            selected: saf?.provider == SyncFolderProvider.googleDrive ||
                                _highlightedProvider == SyncFolderProvider.googleDrive,
                            onTap: saf?.isBusy == true
                                ? null
                                : () => _selectProvider(SyncFolderProvider.googleDrive),
                          ),
                          const SizedBox(height: 10),
                          _syncOptionTile(
                            key: const ValueKey('welcome_sync_onedrive'),
                            icon: Icons.cloud_outlined,
                            title: 'OneDrive',
                            subtitle:
                                'Pick a OneDrive folder if available, or sync via FolderSync / Autosync',
                            selected: saf?.provider == SyncFolderProvider.oneDrive ||
                                _highlightedProvider == SyncFolderProvider.oneDrive,
                            onTap: saf?.isBusy == true
                                ? null
                                : () => _selectProvider(SyncFolderProvider.oneDrive),
                          ),
                          const SizedBox(height: 10),
                          _syncOptionTile(
                            key: const ValueKey('welcome_sync_local'),
                            icon: Icons.folder_copy_outlined,
                            title: 'Local / Synced Folder',
                            subtitle:
                                'Pick any Android folder (e.g., Documents/NotesSync) for Syncthing, FolderSync, or Autosync',
                            selected: saf?.provider == SyncFolderProvider.localSynced ||
                                _highlightedProvider == SyncFolderProvider.localSynced,
                            onTap: saf?.isBusy == true
                                ? null
                                : () => _selectProvider(SyncFolderProvider.localSynced),
                          ),

                          // Friendly 2-step cloud-provider SAF tip
                          if (showCloudTip) ...[
                            const SizedBox(height: 14),
                            Container(
                              key: const ValueKey('welcome_cloud_saf_tip'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.secondaryContainer.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.info_outline_rounded,
                                          size: 17, color: scheme.onSecondaryContainer),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Don\'t see ${_highlightedProvider?.label} in the Android picker?',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12.5,
                                            color: scheme.onSecondaryContainer,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '1. Tap "Local / Synced Folder" and pick a local folder such as Documents/NotesSync.\n'
                                    '2. Link that same folder to ${_highlightedProvider?.label} in FolderSync, Autosync, or Syncthing for automatic two-way cloud sync.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.4,
                                      color: scheme.onSecondaryContainer,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          if (hasFolder) ...[
                            const SizedBox(height: 16),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF2E7D6B).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFF2E7D6B)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.check_circle_rounded,
                                      color: Color(0xFF2E7D6B), size: 20),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Sync Folder Connected: ${saf!.folderName}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          if (saf?.lastError != null || widget.auth.lastError != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.errorContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                saf?.lastError ?? widget.auth.lastError ?? '',
                                style: TextStyle(
                                  color: scheme.onErrorContainer,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],

                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              key: const ValueKey('welcome_continue_btn'),
                              icon: Icon(hasFolder
                                  ? Icons.arrow_forward_rounded
                                  : Icons.offline_pin_outlined),
                              label: Text(
                                hasFolder
                                    ? 'Start Taking Notes'
                                    : 'Skip / Use Local Storage',
                              ),
                              onPressed: widget.auth.isBusy || saf?.isBusy == true
                                  ? null
                                  : widget.onContinueOffline,
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.account_circle_outlined),
                              label: const Text('Or Sign In with Google Account'),
                              onPressed: widget.auth.isBusy
                                  ? null
                                  : () async {
                                      final ok = await widget.auth.signInWithGoogle();
                                      if (ok) widget.onSignedInWithGoogle();
                                    },
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'You can change or disconnect your sync folder anytime in Settings → Sync Folder.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _syncOptionTile({
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? scheme.primaryContainer.withValues(alpha: 0.45)
              : scheme.surfaceContainerLow,
          border: Border.all(
            color: selected ? scheme.primary : Theme.of(context).dividerColor,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: selected
                  ? scheme.primary.withValues(alpha: 0.16)
                  : scheme.surfaceContainerHighest,
              child: Icon(icon, color: selected ? scheme.primary : scheme.onSurface),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
