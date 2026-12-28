import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';
import '../../core/services/saf_sync_service.dart';

/// Central local-first library controller handling notebooks, folders, pages,
/// whiteboards, custom templates, version snapshots, open tabs, and trash.
class LibraryController extends ChangeNotifier {
  LibraryController({required this.db, this.safSync});

  static const _uuid = Uuid();
  final AppDatabase db;
  final SafSyncController? safSync;

  Future<void> _mirrorToSafIfConfigured(String notebookId) async {
    final saf = safSync;
    if (saf == null || !saf.isConfigured) return;
    final nb = await db.getNotebookById(notebookId, _ownerUid);
    if (nb == null || nb.deletedAt != null) return;
    final pages = await db.getPagesForNotebook(notebookId, _ownerUid);
    await saf.mirrorNotebook(nb, pages);
  }

  String _ownerUid = AppDatabase.localOwnerUid;
  String get ownerUid => _ownerUid;

  List<FolderModel> folders = [];
  List<NotebookModel> notebooks = [];
  List<NotebookModel> trashedNotebooks = [];
  List<WhiteboardModel> whiteboards = [];
  List<TemplateModel> customTemplates = [];
  List<SyncConflictModel> conflicts = [];
  List<BackupRecordModel> backups = [];

  // Open multi-document tab IDs
  final List<String> openNotebookTabIds = [];
  bool isLoading = false;

  Future<void> setActiveOwner(String uid) async {
    _ownerUid = uid.isEmpty ? AppDatabase.localOwnerUid : uid;
    openNotebookTabIds.clear();
    await refreshAll();
  }

  Future<void> refreshAll() async {
    isLoading = true;
    notifyListeners();
    try {
      folders = await db.getFolders(_ownerUid);
      notebooks = await db.getNotebooks(_ownerUid);
      trashedNotebooks = await db.getNotebooks(_ownerUid, deletedOnly: true);
      whiteboards = await db.getWhiteboards(_ownerUid);
      customTemplates = await db.getCustomTemplates(_ownerUid);
      conflicts = await db.getSyncConflicts(_ownerUid);
      backups = await db.getBackupHistory(_ownerUid);
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  // -------------------- FOLDERS --------------------

  Future<FolderModel> createFolder({
    required String name,
    String? parentId,
    int colorValue = 0xFF4E68F5,
  }) async {
    final now = DateTime.now();
    final folder = FolderModel(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Untitled Folder' : name.trim(),
      ownerUid: _ownerUid,
      parentId: parentId,
      colorValue: colorValue,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertFolder(folder);
    await refreshAll();
    return folder;
  }

  Future<void> renameFolder(FolderModel folder, String nextName) async {
    await db.upsertFolder(folder.copyWith(
      name: nextName.trim(),
      updatedAt: DateTime.now(),
      version: folder.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
  }

  Future<void> deleteFolder(String folderId) async {
    await db.softDeleteFolder(folderId, _ownerUid);
    await refreshAll();
  }

  // -------------------- NOTEBOOKS --------------------

  Future<NotebookModel> createNotebook({
    required String title,
    String? folderId,
    String coverId = 'obsidian_grid',
    int coverColorValue = 0xFF151A30,
    String? customCoverPath,
    PageSizePreset pageSize = PageSizePreset.a4,
    PageOrientation orientation = PageOrientation.portrait,
    PaperType paperType = PaperType.ruled,
    int paperColorValue = 0xFFFCFBF7,
    String? templateId,
    bool isQuickNote = false,
    bool isPdfDocument = false,
    String? sourcePdfPath,
    int initialPageCount = 1,
    List<String> tags = const [],
  }) async {
    final now = DateTime.now();
    final nbId = _uuid.v4();
    final nb = NotebookModel(
      id: nbId,
      title: title.trim().isEmpty ? 'Untitled Notebook' : title.trim(),
      ownerUid: _ownerUid,
      folderId: folderId,
      coverId: coverId,
      coverColorValue: coverColorValue,
      customCoverPath: customCoverPath,
      isQuickNote: isQuickNote,
      isPdfDocument: isPdfDocument,
      sourcePdfPath: sourcePdfPath,
      tags: tags,
      pageSize: pageSize,
      orientation: orientation,
      defaultPaperType: paperType,
      defaultPaperColorValue: paperColorValue,
      defaultTemplateId: templateId,
      pageCount: initialPageCount,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNotebook(nb);

    final w = orientation == PageOrientation.portrait
        ? pageSize.portraitWidth
        : pageSize.portraitHeight;
    final h = orientation == PageOrientation.portrait
        ? pageSize.portraitHeight
        : pageSize.portraitWidth;

    for (int i = 0; i < initialPageCount; i++) {
      final page = PageModel(
        id: _uuid.v4(),
        notebookId: nbId,
        ownerUid: _ownerUid,
        pageIndex: i,
        paperType: isPdfDocument ? PaperType.customPdf : paperType,
        paperColorValue: paperColorValue,
        templateId: templateId,
        pdfPageIndex: isPdfDocument ? i : null,
        width: w,
        height: h,
        updatedAt: now,
      );
      await db.upsertPage(page);
    }
    registerOpenTab(nbId);
    await refreshAll();
    await _mirrorToSafIfConfigured(nbId);
    return nb;
  }

  Future<NotebookModel> duplicateNotebook(NotebookModel source) async {
    final pages = await db.getPagesForNotebook(source.id, _ownerUid);
    final now = DateTime.now();
    final newId = _uuid.v4();
    final copy = NotebookModel(
      id: newId,
      title: '${source.title} (Copy)',
      ownerUid: _ownerUid,
      folderId: source.folderId,
      coverId: source.coverId,
      coverColorValue: source.coverColorValue,
      customCoverPath: source.customCoverPath,
      isFavorite: false,
      isQuickNote: source.isQuickNote,
      isPdfDocument: source.isPdfDocument,
      sourcePdfPath: source.sourcePdfPath,
      tags: List<String>.from(source.tags),
      pageSize: source.pageSize,
      orientation: source.orientation,
      defaultPaperType: source.defaultPaperType,
      defaultPaperColorValue: source.defaultPaperColorValue,
      defaultTemplateId: source.defaultTemplateId,
      pageCount: pages.length,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNotebook(copy);
    for (int i = 0; i < pages.length; i++) {
      final p = pages[i];
      await db.upsertPage(PageModel(
        id: _uuid.v4(),
        notebookId: newId,
        ownerUid: _ownerUid,
        pageIndex: i,
        paperType: p.paperType,
        paperColorValue: p.paperColorValue,
        templateId: p.templateId,
        customBackgroundPath: p.customBackgroundPath,
        pdfPageIndex: p.pdfPageIndex,
        rotationDegrees: p.rotationDegrees,
        width: p.width,
        height: p.height,
        strokes: p.strokes,
        elements: p.elements,
        recognizedText: p.recognizedText,
        isBookmarked: p.isBookmarked,
        updatedAt: now,
      ));
    }
    await refreshAll();
    await _mirrorToSafIfConfigured(newId);
    return copy;
  }

  Future<void> updateNotebook(NotebookModel updated) async {
    final existing = await db.getNotebookById(updated.id, _ownerUid);
    final baseVersion = existing != null && existing.version > updated.version
        ? existing.version
        : updated.version;
    await db.upsertNotebook(updated.copyWith(
      updatedAt: DateTime.now(),
      version: baseVersion + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
    await _mirrorToSafIfConfigured(updated.id);
  }

  Future<void> toggleFavorite(NotebookModel nb) async {
    await updateNotebook(nb.copyWith(isFavorite: !nb.isFavorite));
  }

  Future<void> moveNotebookToTrash(String notebookId) async {
    openNotebookTabIds.remove(notebookId);
    await db.softDeleteNotebook(notebookId, _ownerUid);
    await refreshAll();
    await safSync?.deleteMirroredNotebook(notebookId);
  }

  Future<void> restoreNotebookFromTrash(String notebookId) async {
    await db.restoreNotebook(notebookId, _ownerUid);
    await refreshAll();
    await _mirrorToSafIfConfigured(notebookId);
  }

  Future<void> permanentlyDeleteNotebook(String notebookId) async {
    openNotebookTabIds.remove(notebookId);
    await db.permanentlyDeleteNotebook(notebookId, _ownerUid);
    await refreshAll();
    await safSync?.deleteMirroredNotebook(notebookId);
  }

  // -------------------- PAGES --------------------

  Future<List<PageModel>> getPages(String notebookId) {
    return db.getPagesForNotebook(notebookId, _ownerUid);
  }

  Future<PageModel> addPageToNotebook(
    NotebookModel nb, {
    int? insertAtIndex,
    PaperType? paperType,
    int? paperColorValue,
    String? templateId,
    int? pdfPageIndex,
  }) async {
    final existing = await db.getPagesForNotebook(nb.id, _ownerUid);
    final idx = (insertAtIndex ?? existing.length).clamp(0, existing.length);
    final now = DateTime.now();

    // Shift subsequent pages if inserting in the middle (e.g. blank page between PDF pages)
    for (int i = existing.length - 1; i >= idx; i--) {
      await db.upsertPage(existing[i].copyWith(
        pageIndex: i + 1,
        updatedAt: now,
      ));
    }

    final w = nb.orientation == PageOrientation.portrait
        ? nb.pageSize.portraitWidth
        : nb.pageSize.portraitHeight;
    final h = nb.orientation == PageOrientation.portrait
        ? nb.pageSize.portraitHeight
        : nb.pageSize.portraitWidth;

    final page = PageModel(
      id: _uuid.v4(),
      notebookId: nb.id,
      ownerUid: _ownerUid,
      pageIndex: idx,
      paperType: paperType ?? nb.defaultPaperType,
      paperColorValue: paperColorValue ?? nb.defaultPaperColorValue,
      templateId: templateId ?? nb.defaultTemplateId,
      pdfPageIndex: pdfPageIndex,
      width: w,
      height: h,
      updatedAt: now,
    );
    await db.upsertPage(page);
    await db.upsertNotebook(nb.copyWith(
      pageCount: existing.length + 1,
      updatedAt: now,
      version: nb.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
    return page;
  }

  Future<void> savePage(NotebookModel nb, PageModel page) async {
    final now = DateTime.now();
    await db.upsertPage(page.copyWith(
      updatedAt: now,
      version: page.version + 1,
    ));
    final latestNb = await db.getNotebookById(nb.id, _ownerUid) ?? nb;
    await db.upsertNotebook(latestNb.copyWith(
      updatedAt: now,
      version: latestNb.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await _mirrorToSafIfConfigured(nb.id);
  }

  Future<void> duplicatePage(NotebookModel nb, PageModel source) async {
    final existing = await db.getPagesForNotebook(nb.id, _ownerUid);
    final idx = (source.pageIndex + 1).clamp(0, existing.length);
    final now = DateTime.now();
    for (int i = existing.length - 1; i >= idx; i--) {
      await db.upsertPage(existing[i].copyWith(pageIndex: i + 1, updatedAt: now));
    }
    await db.upsertPage(PageModel(
      id: _uuid.v4(),
      notebookId: nb.id,
      ownerUid: _ownerUid,
      pageIndex: idx,
      paperType: source.paperType,
      paperColorValue: source.paperColorValue,
      templateId: source.templateId,
      customBackgroundPath: source.customBackgroundPath,
      pdfPageIndex: source.pdfPageIndex,
      rotationDegrees: source.rotationDegrees,
      width: source.width,
      height: source.height,
      strokes: source.strokes,
      elements: source.elements,
      recognizedText: source.recognizedText,
      updatedAt: now,
    ));
    await db.upsertNotebook(nb.copyWith(
      pageCount: existing.length + 1,
      updatedAt: now,
      version: nb.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
  }

  Future<void> deletePage(NotebookModel nb, PageModel page) async {
    final existing = await db.getPagesForNotebook(nb.id, _ownerUid);
    if (existing.length <= 1) return; // Always keep at least one page
    await db.deletePage(page.id, _ownerUid);
    final remaining = existing.where((p) => p.id != page.id).toList();
    final now = DateTime.now();
    for (int i = 0; i < remaining.length; i++) {
      await db.upsertPage(remaining[i].copyWith(pageIndex: i, updatedAt: now));
    }
    await db.upsertNotebook(nb.copyWith(
      pageCount: remaining.length,
      updatedAt: now,
      version: nb.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
  }

  Future<void> reorderPages(
    NotebookModel nb,
    int oldIndex,
    int newIndex,
  ) async {
    final pages = await db.getPagesForNotebook(nb.id, _ownerUid);
    if (oldIndex < 0 || oldIndex >= pages.length) return;
    if (newIndex > oldIndex) newIndex--;
    final item = pages.removeAt(oldIndex);
    pages.insert(newIndex.clamp(0, pages.length), item);
    final now = DateTime.now();
    for (int i = 0; i < pages.length; i++) {
      await db.upsertPage(pages[i].copyWith(pageIndex: i, updatedAt: now));
    }
    await db.upsertNotebook(nb.copyWith(
      updatedAt: now,
      version: nb.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
  }

  Future<void> copyPageToNotebook(
    PageModel source,
    NotebookModel targetNotebook,
  ) async {
    final targetPages =
        await db.getPagesForNotebook(targetNotebook.id, _ownerUid);
    final now = DateTime.now();
    await db.upsertPage(PageModel(
      id: _uuid.v4(),
      notebookId: targetNotebook.id,
      ownerUid: _ownerUid,
      pageIndex: targetPages.length,
      paperType: source.paperType,
      paperColorValue: source.paperColorValue,
      templateId: source.templateId,
      customBackgroundPath: source.customBackgroundPath,
      pdfPageIndex: source.pdfPageIndex,
      rotationDegrees: source.rotationDegrees,
      width: source.width,
      height: source.height,
      strokes: source.strokes,
      elements: source.elements,
      recognizedText: source.recognizedText,
      updatedAt: now,
    ));
    await db.upsertNotebook(targetNotebook.copyWith(
      pageCount: targetPages.length + 1,
      updatedAt: now,
      version: targetNotebook.version + 1,
      syncStatus: SyncStatus.pending,
    ));
    await refreshAll();
  }

  Future<void> snapshotNotebookVersion(
    NotebookModel nb, {
    String reason = 'Manual Snapshot',
  }) async {
    final pages = await db.getPagesForNotebook(nb.id, _ownerUid);
    await db.saveNotebookVersionSnapshot(nb, pages, reason: reason);
  }

  // -------------------- WHITEBOARDS --------------------

  Future<WhiteboardModel> createWhiteboard(String title) async {
    final now = DateTime.now();
    final board = WhiteboardModel(
      id: _uuid.v4(),
      title: title.trim().isEmpty ? 'Infinite Whiteboard' : title.trim(),
      ownerUid: _ownerUid,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertWhiteboard(board);
    await refreshAll();
    return board;
  }

  Future<void> saveWhiteboard(WhiteboardModel board) async {
    await db.upsertWhiteboard(board);
    await refreshAll();
  }

  Future<void> deleteWhiteboard(String id) async {
    await db.softDeleteWhiteboard(id, _ownerUid);
    await refreshAll();
  }

  // -------------------- TEMPLATES --------------------

  Future<void> saveCustomTemplate(TemplateModel template) async {
    await db.upsertTemplate(template.copyWith(ownerUid: _ownerUid));
    await refreshAll();
  }

  Future<void> deleteCustomTemplate(String id) async {
    await db.deleteTemplate(id, _ownerUid);
    await refreshAll();
  }

  // -------------------- TABS --------------------

  void registerOpenTab(String notebookId) {
    if (!openNotebookTabIds.contains(notebookId)) {
      openNotebookTabIds.add(notebookId);
      if (openNotebookTabIds.length > 8) {
        openNotebookTabIds.removeAt(0);
      }
      notifyListeners();
    }
  }

  void closeTab(String notebookId) {
    openNotebookTabIds.remove(notebookId);
    notifyListeners();
  }
}
