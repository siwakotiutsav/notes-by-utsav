import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/branding/app_branding.dart';
import '../../core/models/models.dart';
import '../../core/services/saf_sync_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/soft_keyboard_service.dart';
import '../audio/audio_note_service.dart';
import '../auth/auth_service.dart';
import '../backup/backup_service.dart';
import '../drive/google_drive_sync_service.dart';
import '../notebooks/notebook_covers.dart';
import '../notebooks/notebook_editor_screen.dart';
import '../notebooks/notebook_repository.dart';
import '../pdf/pdf_service.dart';
import '../planners/planner_suite_view.dart';
import '../settings/settings_view.dart';
import '../sync/cloud_sync_service.dart';
import '../templates/template_gallery_view.dart';
import '../updates/github_update_service.dart';
import '../updates/update_dialog.dart';
import '../whiteboard/whiteboard_screen.dart';
import '../wifi_sync/wifi_sync_service.dart';

enum DashboardSection {
  myNotebooks('My Notebooks', Icons.book_outlined),
  recent('Recent Notes', Icons.history_rounded),
  allNotes('All Notes', Icons.library_books_outlined),
  folders('Folders', Icons.folder_outlined),
  favorites('Favorites', Icons.star_outline_rounded),
  templates('Templates', Icons.dashboard_customize_outlined),
  weeklyPlanner('Weekly Planner', Icons.calendar_view_week_outlined),
  quickNotes('Quick Notes', Icons.bolt_outlined),
  whiteboards('Whiteboards', Icons.draw_outlined),
  importedPdfs('Imported PDFs', Icons.picture_as_pdf_outlined),
  trash('Trash', Icons.delete_outline_rounded),
  settings('Settings', Icons.settings_outlined);

  const DashboardSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum SortMode {
  updatedDesc('Recently Modified'),
  titleAsc('Title (A–Z)'),
  createdDesc('Newest Created');

  const SortMode(this.label);
  final String label;
}

/// Tablet-first Home Dashboard with collapsible sidebar, responsive phone
/// drawer, search across notes/handwriting/PDFs, grid & list views, nested
/// folders, sync & backup status, and Google account header.
class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({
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
    required this.audioController,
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
  final AudioNoteController audioController;
  final Future<void> Function() onAccountChanged;

  @override
  State<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends State<HomeDashboardScreen> {
  final GitHubUpdateService _updateService = GitHubUpdateService();
  DashboardSection _section = DashboardSection.myNotebooks;
  bool _gridView = true;
  SortMode _sortMode = SortMode.updatedDesc;
  String? _activeFolderId;
  String _searchQuery = '';
  List<Map<String, dynamic>> _searchResults = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdatesOnLaunch());
  }

  Future<void> _checkForUpdatesOnLaunch() async {
    final autoEnabled = await _updateService.isAutoCheckEnabled();
    if (!autoEnabled || !mounted) return;
    final result = await _updateService.checkForUpdates();
    if (!mounted || !result.hasUpdate || result.latestRelease == null) return;
    final dismissedTag = await _updateService.getDismissedReleaseTag();
    if (dismissedTag == result.latestRelease!.tagName) return;
    if (!mounted) return;
    await UpdateAvailableDialog.show(
      context,
      updateService: _updateService,
      currentVersion: result.currentVersion,
      release: result.latestRelease!,
    );
  }

  Future<void> _runSearch(String query) async {
    setState(() => _searchQuery = query);
    if (query.trim().isEmpty) {
      setState(() => _searchResults = []);
      return;
    }
    final hits = await widget.libraryController.db
        .searchContent(widget.libraryController.ownerUid, query);
    if (mounted) setState(() => _searchResults = hits);
  }

  void _openNotebook(NotebookModel nb, {int pageIndex = 0}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotebookEditorScreen(
          notebook: nb,
          library: widget.libraryController,
          settings: widget.settingsController.settings,
          settingsController: widget.settingsController,
          softKeyboardController: widget.softKeyboardController,
          driveSyncController: widget.driveSyncController,
          audioController: widget.audioController,
          initialPageIndex: pageIndex,
          onSwitchNotebook: (target, {int pageIndex = 0}) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => NotebookEditorScreen(
                  notebook: target,
                  library: widget.libraryController,
                  settings: widget.settingsController.settings,
                  settingsController: widget.settingsController,
                  softKeyboardController: widget.softKeyboardController,
                  driveSyncController: widget.driveSyncController,
                  audioController: widget.audioController,
                  initialPageIndex: pageIndex,
                  onSwitchNotebook: (next, {int pageIndex = 0}) =>
                      _openNotebook(next, pageIndex: pageIndex),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openCreateNotebookDialog({TemplateModel? template}) async {
    final s = widget.settingsController.settings;
    final titleCtrl = TextEditingController(text: template?.name ?? '');
    final tagsCtrl = TextEditingController();
    var cover = NotebookCoverCatalog.presets.first;
    var paperType = template?.paperType ?? s.defaultPaperType;
    final paperColor = template?.paperColorValue ?? s.defaultPaperColor;
    var pageSize = PageSizePreset.a4;
    var orientation = template?.orientation ?? PageOrientation.portrait;
    String? folderId = _activeFolderId;
    String? customCoverPath;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(template == null ? 'Create New Notebook' : 'New from ${template.name}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: titleCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Notebook Title',
                      hintText: 'e.g. Quantum Mechanics, Research Notes...',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: tagsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tags (comma-separated)',
                      hintText: 'physics, lecture, spring',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Cover Design', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in NotebookCoverCatalog.presets)
                        GestureDetector(
                          onTap: () => setLocal(() {
                            cover = c;
                            customCoverPath = null;
                          }),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Color(c.primaryColor),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: cover.id == c.id ? Colors.amber : Colors.transparent,
                                width: 3,
                              ),
                            ),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.image_outlined, size: 16),
                        label: Text(customCoverPath == null ? 'Custom Cover' : 'Custom Image'),
                        onPressed: () async {
                          final img = await ImagePicker()
                              .pickImage(source: ImageSource.gallery);
                          if (img != null) setLocal(() => customCoverPath = img.path);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<PaperType>(
                          value: paperType,
                          decoration: const InputDecoration(labelText: 'Paper'),
                          items: PaperType.values
                              .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                              .toList(),
                          onChanged: (v) => setLocal(() => paperType = v ?? paperType),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<PageSizePreset>(
                          value: pageSize,
                          decoration: const InputDecoration(labelText: 'Size'),
                          items: PageSizePreset.values
                              .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                              .toList(),
                          onChanged: (v) => setLocal(() => pageSize = v ?? pageSize),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<PageOrientation>(
                    segments: const [
                      ButtonSegment(value: PageOrientation.portrait, label: Text('Portrait')),
                      ButtonSegment(value: PageOrientation.landscape, label: Text('Landscape')),
                    ],
                    selected: {orientation},
                    onSelectionChanged: (v) => setLocal(() => orientation = v.first),
                  ),
                  if (widget.libraryController.folders.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      value: folderId,
                      decoration: const InputDecoration(labelText: 'Folder (optional)'),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('No Folder')),
                        for (final f in widget.libraryController.folders)
                          DropdownMenuItem(value: f.id, child: Text(f.name)),
                      ],
                      onChanged: (v) => setLocal(() => folderId = v),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final tags = tagsCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final nb = await widget.libraryController.createNotebook(
        title: titleCtrl.text.trim().isEmpty ? 'Untitled Notebook' : titleCtrl.text.trim(),
        folderId: folderId,
        coverId: cover.id,
        coverColorValue: cover.primaryColor,
        customCoverPath: customCoverPath,
        pageSize: pageSize,
        orientation: orientation,
        paperType: paperType,
        paperColorValue: paperColor,
        templateId: template?.id,
        tags: tags,
      );
      if (mounted) _openNotebook(nb);
    }
  }

  Future<void> _importPdfNotebook() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (res == null || res.files.single.path == null) return;
    final srcPath = res.files.single.path!;
    final bytes = await File(srcPath).readAsBytes();
    final pageCount = await PdfDocumentService.estimatePageCount(bytes);
    final fileName = res.files.single.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');

    final nb = await widget.libraryController.createNotebook(
      title: fileName.isEmpty ? 'Imported PDF' : fileName,
      folderId: _activeFolderId,
      coverId: 'terracotta_studio',
      coverColorValue: 0xFFB83B5E,
      isPdfDocument: true,
      paperType: PaperType.customPdf,
      initialPageCount: pageCount.clamp(1, 200),
    );

    final preservedPath = await PdfDocumentService.importPdfCopy(srcPath, nb.id);
    final updatedNb = nb.copyWith(sourcePdfPath: preservedPath);
    await widget.libraryController.updateNotebook(updatedNb);

    // Index extracted PDF text offline for fast search
    final extracted = PdfDocumentService.extractSearchableText(bytes);
    if (extracted.isNotEmpty) {
      await widget.libraryController.db.savePdfPageText(
        updatedNb.id,
        0,
        widget.libraryController.ownerUid,
        extracted,
      );
    }
    if (mounted) _openNotebook(updatedNb);
  }

  Future<void> _createQuickNote() async {
    final stamp = DateFormat('MMM d, HH:mm').format(DateTime.now());
    final nb = await widget.libraryController.createNotebook(
      title: 'Quick Note • $stamp',
      coverId: 'amber_folio',
      coverColorValue: 0xFFC98524,
      isQuickNote: true,
      paperType: PaperType.dotGrid,
    );
    if (mounted) _openNotebook(nb);
  }

  Future<void> _createFolderDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Folder Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Create')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      await widget.libraryController.createFolder(
        name: name.trim(),
        parentId: _activeFolderId,
      );
    }
  }

  Future<void> _createWhiteboardDialog() async {
    final ctrl = TextEditingController(text: 'Research Whiteboard');
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Infinite Whiteboard'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Whiteboard Title'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Create')),
        ],
      ),
    );
    if (title != null) {
      final board = await widget.libraryController.createWhiteboard(title);
      if (mounted) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => WhiteboardScreen(
              board: board,
              settings: widget.settingsController.settings,
              onSave: widget.libraryController.saveWhiteboard,
            ),
          ),
        );
      }
    }
  }

  List<NotebookModel> _filteredNotebooks() {
    var list = List<NotebookModel>.from(widget.libraryController.notebooks);
    switch (_section) {
      case DashboardSection.myNotebooks:
        list = list.where((n) => !n.isPdfDocument && !n.isQuickNote).toList();
        break;
      case DashboardSection.recent:
        list = list.take(12).toList();
        break;
      case DashboardSection.allNotes:
        break;
      case DashboardSection.folders:
        list = list.where((n) => n.folderId == _activeFolderId).toList();
        break;
      case DashboardSection.favorites:
        list = list.where((n) => n.isFavorite).toList();
        break;
      case DashboardSection.quickNotes:
        list = list.where((n) => n.isQuickNote).toList();
        break;
      case DashboardSection.importedPdfs:
        list = list.where((n) => n.isPdfDocument).toList();
        break;
      case DashboardSection.trash:
        return widget.libraryController.trashedNotebooks;
      default:
        break;
    }

    switch (_sortMode) {
      case SortMode.updatedDesc:
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        break;
      case SortMode.titleAsc:
        list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case SortMode.createdDesc:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        break;
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 820;
    final s = widget.settingsController.settings;
    final sidebarCollapsed = s.sidebarCollapsed;

    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.libraryController,
        widget.authController,
        widget.syncController,
        widget.driveSyncController,
        widget.settingsController,
      ]),
      builder: (context, _) {
        return Scaffold(
          drawer: isWide ? null : Drawer(child: _buildSidebar(compact: false, isDrawer: true)),
          body: SafeArea(
            child: Row(
              children: [
                if (isWide) _buildSidebar(compact: sidebarCollapsed, isDrawer: false),
                Expanded(
                  child: Column(
                    children: [
                      _buildTopBar(isWide: isWide),
                      Expanded(child: _buildMainContent()),
                    ],
                  ),
                ),
              ],
            ),
          ),
          floatingActionButton: _section == DashboardSection.settings ||
                  _section == DashboardSection.weeklyPlanner
              ? null
              : FloatingActionButton.extended(
                  onPressed: () {
                    if (_section == DashboardSection.whiteboards) {
                      _createWhiteboardDialog();
                    } else if (_section == DashboardSection.importedPdfs) {
                      _importPdfNotebook();
                    } else if (_section == DashboardSection.quickNotes) {
                      _createQuickNote();
                    } else {
                      _openCreateNotebookDialog();
                    }
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: Text(
                    _section == DashboardSection.whiteboards
                        ? 'New Whiteboard'
                        : _section == DashboardSection.importedPdfs
                            ? 'Import PDF'
                            : _section == DashboardSection.quickNotes
                                ? 'Quick Note'
                                : 'New Notebook',
                  ),
                ),
        );
      },
    );
  }

  Widget _buildSidebar({required bool compact, required bool isDrawer}) {
    final scheme = Theme.of(context).colorScheme;
    final auth = widget.authController;
    final lib = widget.libraryController;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: compact ? 76 : 256,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(right: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 16, 10, 12),
            child: Row(
              children: [
                const UtsavBrandLogo(size: 38, borderRadius: 10),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          UtsavBrand.shortName,
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        Text(
                          UtsavBrand.developerLine,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
                if (!isDrawer)
                  IconButton(
                    tooltip: compact ? 'Expand sidebar' : 'Collapse sidebar',
                    icon: Icon(
                      compact ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
                      size: 20,
                    ),
                    onPressed: () {
                      final s = widget.settingsController.settings;
                      widget.settingsController
                          .update(s.copyWith(sidebarCollapsed: !s.sidebarCollapsed));
                    },
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final sec in DashboardSection.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: ListTile(
                      dense: true,
                      selected: _section == sec,
                      selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      leading: Icon(sec.icon, size: 20),
                      title: compact
                          ? null
                          : Text(
                              sec.label,
                              style: TextStyle(
                                fontWeight:
                                    _section == sec ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                      trailing: compact
                          ? null
                          : (sec == DashboardSection.trash && lib.trashedNotebooks.isNotEmpty)
                              ? Badge(label: Text('${lib.trashedNotebooks.length}'))
                              : null,
                      onTap: () {
                        setState(() {
                          _section = sec;
                          if (sec != DashboardSection.folders) _activeFolderId = null;
                        });
                        if (isDrawer) Navigator.pop(context);
                      },
                    ),
                  ),
              ],
            ),
          ),
          // Account & Sync footer
          const Divider(height: 1),
          ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 16,
              backgroundImage: auth.account.photoUrl != null
                  ? NetworkImage(auth.account.photoUrl!)
                  : null,
              child: auth.account.photoUrl == null
                  ? Icon(auth.isSignedIn ? Icons.person : Icons.offline_bolt, size: 16)
                  : null,
            ),
            title: compact
                ? null
                : Text(
                    auth.account.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
            subtitle: compact
                ? null
                : Text(
                    auth.isSignedIn ? 'Cloud account' : 'Offline mode',
                    style: const TextStyle(fontSize: 11),
                  ),
            onTap: () => setState(() => _section = DashboardSection.settings),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar({required bool isWide}) {
    final lib = widget.libraryController;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Row(
        children: [
          if (!isWide)
            Builder(
              builder: (ctx) => IconButton(
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => Scaffold.of(ctx).openDrawer(),
              ),
            ),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: TextField(
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: 'Search notebooks, handwriting, PDFs, tags...',
                  isDense: true,
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => _runSearch(''),
                        )
                      : null,
                ),
                onChanged: _runSearch,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Unobtrusive Google Drive Cloud Status Pill (all 6 required states)
          _buildCloudStatusChip(isWide: isWide),
          if (isWide) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: lib.backups.isEmpty
                  ? 'No backup created yet'
                  : 'Last backup: ${lib.backups.first.createdAt.toLocal().toString().substring(0, 16)}',
              child: IconButton(
                icon: const Icon(Icons.verified_user_outlined),
                onPressed: () => setState(() => _section = DashboardSection.settings),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCloudStatusChip({required bool isWide}) {
    final drive = widget.driveSyncController;
    final lib = widget.libraryController;
    final state = drive.badgeState;

    IconData icon;
    Color? tint;
    switch (state) {
      case CloudSyncBadgeState.savedLocally:
        icon = Icons.save_outlined;
        tint = null;
        break;
      case CloudSyncBadgeState.syncing:
        icon = Icons.sync_rounded;
        tint = Theme.of(context).colorScheme.primary;
        break;
      case CloudSyncBadgeState.synced:
        icon = Icons.cloud_done_outlined;
        tint = Colors.green.shade700;
        break;
      case CloudSyncBadgeState.offline:
        icon = Icons.cloud_off_outlined;
        tint = Colors.orange.shade700;
        break;
      case CloudSyncBadgeState.syncFailed:
        icon = Icons.cloud_off_rounded;
        tint = Theme.of(context).colorScheme.error;
        break;
      case CloudSyncBadgeState.conflictDetected:
        icon = Icons.warning_amber_rounded;
        tint = Theme.of(context).colorScheme.error;
        break;
    }

    return Tooltip(
      message: drive.statusDetail,
      child: ActionChip(
        avatar: drive.isSyncing
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, size: 16, color: tint),
        label: Text(
          isWide ? state.label : '',
          style: TextStyle(fontSize: 12, color: tint, fontWeight: FontWeight.w600),
        ),
        onPressed: () async {
          if (!drive.isConnected) {
            setState(() => _section = DashboardSection.settings);
            return;
          }
          final res = await drive.syncNow(ownerUid: lib.ownerUid);
          await lib.refreshAll();
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(res.message)));
          }
        },
      ),
    );
  }

  Widget _buildMainContent() {
    if (_searchQuery.trim().isNotEmpty) {
      return _buildSearchResultsView();
    }

    switch (_section) {
      case DashboardSection.templates:
        return TemplateGalleryView(
          customTemplates: widget.libraryController.customTemplates,
          ownerUid: widget.libraryController.ownerUid,
          onUseTemplate: (t) => _openCreateNotebookDialog(template: t),
          onSaveCustomTemplate: widget.libraryController.saveCustomTemplate,
          onDeleteCustomTemplate: widget.libraryController.deleteCustomTemplate,
        );
      case DashboardSection.weeklyPlanner:
        return PlannerSuiteView(
          db: widget.libraryController.db,
          ownerUid: widget.libraryController.ownerUid,
          settings: widget.settingsController.settings,
        );
      case DashboardSection.whiteboards:
        return _buildWhiteboardsView();
      case DashboardSection.settings:
        return SettingsView(
          settingsController: widget.settingsController,
          softKeyboardController: widget.softKeyboardController,
          safSyncController: widget.safSyncController,
          wifiSyncController: widget.wifiSyncController,
          authController: widget.authController,
          libraryController: widget.libraryController,
          syncController: widget.syncController,
          driveSyncController: widget.driveSyncController,
          backupService: widget.backupService,
          onAccountChanged: widget.onAccountChanged,
        );
      default:
        return _buildNotebookLibraryView();
    }
  }

  Widget _buildSearchResultsView() {
    if (_searchResults.isEmpty) {
      return Center(
        child: Text('No matching notes, handwriting, or PDF text for "$_searchQuery".'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: _searchResults.length,
      separatorBuilder: (_, __) => const Divider(),
      itemBuilder: (_, i) {
        final hit = _searchResults[i];
        return ListTile(
          leading: Icon(
            hit['kind'] == 'whiteboard'
                ? Icons.draw_outlined
                : hit['kind'] == 'pdf_page'
                    ? Icons.picture_as_pdf_outlined
                    : Icons.menu_book_outlined,
          ),
          title: Text(hit['title'].toString()),
          subtitle: Text(hit['subtitle'].toString()),
          onTap: () {
            if (hit['kind'] == 'whiteboard') {
              final wb = widget.libraryController.whiteboards
                  .where((b) => b.id == hit['id']);
              if (wb.isNotEmpty) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => WhiteboardScreen(
                      board: wb.first,
                      settings: widget.settingsController.settings,
                      onSave: widget.libraryController.saveWhiteboard,
                    ),
                  ),
                );
              }
            } else {
              final nb = widget.libraryController.notebooks
                  .where((n) => n.id == hit['id']);
              if (nb.isNotEmpty) {
                _openNotebook(nb.first, pageIndex: (hit['pageIndex'] as int?) ?? 0);
              }
            }
          },
        );
      },
    );
  }

  Widget _buildWhiteboardsView() {
    final boards = widget.libraryController.whiteboards;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            children: [
              Text('Infinite Whiteboards',
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const Spacer(),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('New Whiteboard'),
                onPressed: _createWhiteboardDialog,
              ),
            ],
          ),
        ),
        Expanded(
          child: boards.isEmpty
              ? const Center(
                  child: Text('Create an infinite canvas for derivations, mind maps, and brainstorming.'),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 280,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    childAspectRatio: 1.25,
                  ),
                  itemCount: boards.length,
                  itemBuilder: (_, i) {
                    final b = boards[i];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => WhiteboardScreen(
                              board: b,
                              settings: widget.settingsController.settings,
                              onSave: widget.libraryController.saveWhiteboard,
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.draw_outlined),
                                  const Spacer(),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18),
                                    onPressed: () =>
                                        widget.libraryController.deleteWhiteboard(b.id),
                                  ),
                                ],
                              ),
                              const Spacer(),
                              Text(b.title,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 16)),
                              Text(
                                '${b.strokes.length} strokes • ${b.elements.length} notes',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildNotebookLibraryView() {
    final items = _filteredNotebooks();
    final subFolders = _section == DashboardSection.folders
        ? widget.libraryController.folders
            .where((f) => f.parentId == _activeFolderId)
            .toList()
        : const <FolderModel>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_section == DashboardSection.folders && _activeFolderId != null)
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => setState(() => _activeFolderId = null),
                    ),
                  Text(
                    _section.label,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 10),
                  Chip(label: Text('${items.length}')),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_section == DashboardSection.folders)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                        label: const Text('New Folder'),
                        onPressed: _createFolderDialog,
                      ),
                    ),
                  if (_section == DashboardSection.importedPdfs)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.upload_file_outlined, size: 18),
                        label: const Text('Import PDF'),
                        onPressed: _importPdfNotebook,
                      ),
                    ),
                  DropdownButton<SortMode>(
                    value: _sortMode,
                    underline: const SizedBox.shrink(),
                    items: SortMode.values
                        .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                        .toList(),
                    onChanged: (v) => setState(() => _sortMode = v ?? _sortMode),
                  ),
                  IconButton(
                    tooltip: _gridView ? 'Switch to List View' : 'Switch to Grid View',
                    icon: Icon(_gridView ? Icons.view_list_rounded : Icons.grid_view_rounded),
                    onPressed: () => setState(() => _gridView = !_gridView),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Sub-folders row
        if (subFolders.isNotEmpty)
          SizedBox(
            height: 68,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              itemCount: subFolders.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final f = subFolders[i];
                return ActionChip(
                  avatar: Icon(Icons.folder_rounded, color: Color(f.colorValue)),
                  label: Text(f.name),
                  onPressed: () => setState(() => _activeFolderId = f.id),
                );
              },
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_section.icon, size: 48, color: Colors.grey),
                      const SizedBox(height: 10),
                      Text(
                        _section == DashboardSection.trash
                            ? 'Trash is empty.'
                            : 'No items in ${_section.label} yet.',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      if (_section != DashboardSection.trash)
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.add_rounded),
                          label: Text(_section == DashboardSection.importedPdfs
                              ? 'Import a PDF'
                              : 'Create First Notebook'),
                          onPressed: _section == DashboardSection.importedPdfs
                              ? _importPdfNotebook
                              : () => _openCreateNotebookDialog(),
                        ),
                    ],
                  ),
                )
              : _gridView
                  ? _buildNotebookGrid(items)
                  : _buildNotebookList(items),
        ),
      ],
    );
  }

  Widget _buildNotebookGrid(List<NotebookModel> items) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final cols = (constraints.maxWidth / 200).floor().clamp(2, 6);
        return GridView.builder(
          padding: const EdgeInsets.all(20),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 20,
            crossAxisSpacing: 18,
            childAspectRatio: 0.72,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final nb = items[i];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: nb.isDeleted ? null : () => _openNotebook(nb),
                    child: NotebookCoverWidget(
                      title: nb.title,
                      coverId: nb.coverId,
                      coverColorValue: nb.coverColorValue,
                      customCoverPath: nb.customCoverPath,
                      isPdf: nb.isPdfDocument,
                      isFavorite: nb.isFavorite,
                      pageCount: nb.pageCount,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            nb.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          Text(
                            DateFormat('MMM d, HH:mm').format(nb.updatedAt),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    _notebookMenu(nb),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildNotebookList(List<NotebookModel> items) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final nb = items[i];
        return ListTile(
          leading: SizedBox(
            width: 40,
            height: 52,
            child: NotebookCoverWidget(
              title: '',
              coverId: nb.coverId,
              coverColorValue: nb.coverColorValue,
              isPdf: nb.isPdfDocument,
              isFavorite: nb.isFavorite,
              pageCount: nb.pageCount,
            ),
          ),
          title: Text(nb.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
            '${nb.pageCount} pages • Updated ${DateFormat('MMM d, yyyy HH:mm').format(nb.updatedAt)}',
          ),
          trailing: _notebookMenu(nb),
          onTap: nb.isDeleted ? null : () => _openNotebook(nb),
        );
      },
    );
  }

  Widget _notebookMenu(NotebookModel nb) {
    if (nb.isDeleted) {
      return PopupMenuButton<String>(
        iconSize: 18,
        onSelected: (v) async {
          if (v == 'restore') {
            await widget.libraryController.restoreNotebookFromTrash(nb.id);
          } else if (v == 'purge') {
            await widget.libraryController.permanentlyDeleteNotebook(nb.id);
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'restore', child: Text('Restore Notebook')),
          PopupMenuItem(
            value: 'purge',
            child: Text('Delete Permanently', style: TextStyle(color: Colors.red)),
          ),
        ],
      );
    }

    return PopupMenuButton<String>(
      iconSize: 18,
      onSelected: (v) async {
        if (v == 'fav') {
          await widget.libraryController.toggleFavorite(nb);
        } else if (v == 'rename') {
          final ctrl = TextEditingController(text: nb.title);
          final next = await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Rename Notebook'),
              content: TextField(controller: ctrl, autofocus: true),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Save')),
              ],
            ),
          );
          if (next != null && next.trim().isNotEmpty) {
            await widget.libraryController.updateNotebook(nb.copyWith(title: next.trim()));
          }
        } else if (v == 'dup') {
          await widget.libraryController.duplicateNotebook(nb);
        } else if (v == 'export_nbu') {
          final f = await widget.backupService.exportSingleNotebook(
            notebook: nb,
            ownerUid: widget.libraryController.ownerUid,
          );
          await Share.shareXFiles([XFile(f.path)], text: '${nb.title} (.nbu)');
        } else if (v == 'trash') {
          await widget.libraryController.moveNotebookToTrash(nb.id);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'fav',
          child: Text(nb.isFavorite ? 'Remove Favorite' : 'Add to Favorites'),
        ),
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'dup', child: Text('Duplicate')),
        const PopupMenuItem(value: 'export_nbu', child: Text('Export Notebook (.nbu)')),
        const PopupMenuItem(
          value: 'trash',
          child: Text('Move to Trash', style: TextStyle(color: Colors.red)),
        ),
      ],
    );
  }
}
