import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../handwriting/paper_painter.dart';
import 'template_catalog.dart';

/// Free, offline-capable Template Gallery featuring all 40 built-in templates
/// plus custom user-created, duplicated, and custom-PDF templates.
class TemplateGalleryView extends StatefulWidget {
  const TemplateGalleryView({
    super.key,
    required this.customTemplates,
    required this.ownerUid,
    required this.onUseTemplate,
    required this.onSaveCustomTemplate,
    required this.onDeleteCustomTemplate,
  });

  final List<TemplateModel> customTemplates;
  final String ownerUid;
  final Future<void> Function(TemplateModel template) onUseTemplate;
  final Future<void> Function(TemplateModel template) onSaveCustomTemplate;
  final Future<void> Function(String id) onDeleteCustomTemplate;

  @override
  State<TemplateGalleryView> createState() => _TemplateGalleryViewState();
}

class _TemplateGalleryViewState extends State<TemplateGalleryView> {
  static const _uuid = Uuid();
  TemplateCategory? _selectedCategory;
  String _query = '';

  List<TemplateModel> get _filtered {
    final all = [...widget.customTemplates, ...TemplateCatalog.builtInTemplates];
    return all.where((t) {
      if (_selectedCategory != null && t.category != _selectedCategory) {
        return false;
      }
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return t.name.toLowerCase().contains(q) ||
            t.description.toLowerCase().contains(q) ||
            t.category.label.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  Future<void> _openCreateTemplateDialog({TemplateModel? base}) async {
    final nameCtrl = TextEditingController(
      text: base != null ? '${base.name} (Copy)' : '',
    );
    final descCtrl = TextEditingController(
      text: base?.description ?? 'Custom reusable template',
    );
    var paperType = base?.paperType ?? PaperType.dotGrid;
    var orientation = base?.orientation ?? PageOrientation.portrait;
    final accentColor = base?.accentColorValue ?? 0xFF4E68F5;
    var paperColor = base?.paperColorValue ?? 0xFFFCFBF7;
    String? pdfPath = base?.customPdfPath;

    final created = await showDialog<TemplateModel>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(base == null ? 'Create Custom Template' : 'Duplicate & Customize'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Template Name'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<PaperType>(
                    initialValue: paperType,
                    decoration: const InputDecoration(labelText: 'Base Paper Pattern'),
                    items: PaperType.values
                        .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                        .toList(),
                    onChanged: (v) => setLocal(() => paperType = v ?? paperType),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<PageOrientation>(
                    segments: const [
                      ButtonSegment(value: PageOrientation.portrait, label: Text('Portrait')),
                      ButtonSegment(value: PageOrientation.landscape, label: Text('Landscape')),
                    ],
                    selected: {orientation},
                    onSelectionChanged: (s) => setLocal(() => orientation = s.first),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text('Paper tint: '),
                      const SizedBox(width: 8),
                      for (final c in const [
                        0xFFFCFBF7,
                        0xFFFFFFFF,
                        0xFFF4F8F2,
                        0xFFFFF8EC,
                        0xFF171B26,
                      ])
                        GestureDetector(
                          onTap: () => setLocal(() => paperColor = c),
                          child: Container(
                            width: 24,
                            height: 24,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: paperColor == c ? Colors.indigo : Colors.grey,
                                width: paperColor == c ? 2.5 : 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: Text(pdfPath == null
                        ? 'Use Custom PDF Page as Template'
                        : 'PDF attached'),
                    onPressed: () async {
                      final res = await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: ['pdf'],
                      );
                      if (res != null && res.files.single.path != null) {
                        setLocal(() {
                          pdfPath = res.files.single.path;
                          paperType = PaperType.customPdf;
                        });
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(
                  ctx,
                  TemplateModel(
                    id: 'custom_${_uuid.v4().substring(0, 8)}',
                    name: nameCtrl.text.trim(),
                    category: TemplateCategory.custom,
                    description: descCtrl.text.trim(),
                    paperType: paperType,
                    paperColorValue: paperColor,
                    accentColorValue: accentColor,
                    orientation: orientation,
                    isCustom: true,
                    customPdfPath: pdfPath,
                    ownerUid: widget.ownerUid,
                  ),
                );
              },
              child: const Text('Save Template'),
            ),
          ],
        ),
      ),
    );

    if (created != null) {
      await widget.onSaveCustomTemplate(created);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top header bar
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Template Library',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${TemplateCatalog.builtInTemplates.length} built-in free templates + ${widget.customTemplates.length} custom • Offline ready',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: 'Filter templates...',
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New Template'),
                    onPressed: () => _openCreateTemplateDialog(),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Category chips
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('All (40+)'),
                selected: _selectedCategory == null,
                onSelected: (_) => setState(() => _selectedCategory = null),
              ),
              const SizedBox(width: 8),
              for (final cat in TemplateCategory.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat.label),
                    selected: _selectedCategory == cat,
                    onSelected: (_) => setState(() => _selectedCategory = cat),
                  ),
                ),
            ],
          ),
        ),
        // Responsive Grid of live template previews
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cols = (constraints.maxWidth / 215).floor().clamp(2, 6);
              return GridView.builder(
                padding: const EdgeInsets.all(20),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  childAspectRatio: 0.72,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => _buildTemplateCard(items[i]),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTemplateCard(TemplateModel t) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onUseTemplate(t),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                margin: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(
                  painter: PaperBackgroundPainter(
                    paperType: t.paperType,
                    paperColor: Color(t.paperColorValue),
                    templateId: t.id,
                    accentColor: Color(t.accentColorValue),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        Text(
                          t.category.label,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                              ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    iconSize: 18,
                    onSelected: (v) {
                      if (v == 'use') widget.onUseTemplate(t);
                      if (v == 'dup') _openCreateTemplateDialog(base: t);
                      if (v == 'del') widget.onDeleteCustomTemplate(t.id);
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                          value: 'use', child: Text('Create Notebook')),
                      const PopupMenuItem(
                          value: 'dup', child: Text('Duplicate & Customize')),
                      if (t.isCustom)
                        const PopupMenuItem(
                          value: 'del',
                          child: Text('Delete', style: TextStyle(color: Colors.red)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
