import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';
import '../handwriting/canvas_widget.dart';

/// Pure date-math helper for Weekly/Daily/Monthly/Yearly planner navigation.
/// Exposed for automated unit testing as well as UI navigation.
class PlannerDateHelper {
  PlannerDateHelper._();

  /// Returns the Monday of the ISO week containing [date].
  static DateTime startOfWeek(DateTime date) {
    final normalized = DateTime(date.year, date.month, date.day);
    return normalized.subtract(Duration(days: normalized.weekday - 1));
  }

  /// Returns the 7 dates Monday..Sunday for the week containing [date].
  static List<DateTime> weekDays(DateTime date) {
    final monday = startOfWeek(date);
    return List.generate(7, (i) => monday.add(Duration(days: i)));
  }

  static String weekKey(DateTime date) {
    final monday = startOfWeek(date);
    return DateFormat('yyyy-MM-dd').format(monday);
  }

  static String dayKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

  static String monthKey(DateTime date) => DateFormat('yyyy-MM').format(date);

  static String yearKey(DateTime date) => '${date.year}';
}

/// Flagship Interactive Planner Suite (Weekly Minimal/Detailed/Academic,
/// Daily, Monthly, Yearly) with interactive structured fields AND direct
/// S Pen handwriting overlay canvas.
class PlannerSuiteView extends StatefulWidget {
  const PlannerSuiteView({
    super.key,
    required this.db,
    required this.ownerUid,
    required this.settings,
  });

  final AppDatabase db;
  final String ownerUid;
  final AppSettings settings;

  @override
  State<PlannerSuiteView> createState() => _PlannerSuiteViewState();
}

class _PlannerSuiteViewState extends State<PlannerSuiteView> {
  static const _uuid = Uuid();

  PlannerKind _kind = PlannerKind.weeklyAcademic;
  DateTime _anchorDate = DateTime.now();
  bool _handwritingOverlayMode = false;
  CanvasTool _canvasTool = CanvasTool.pen;
  final Color _penColor = const Color(0xFF1A2347);

  PlannerEntryModel? _entry;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadCurrentEntry();
  }

  @override
  void didUpdateWidget(covariant PlannerSuiteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ownerUid != widget.ownerUid) {
      _loadCurrentEntry();
    }
  }

  String get _currentDateKey {
    switch (_kind) {
      case PlannerKind.weeklyMinimal:
      case PlannerKind.weeklyDetailed:
      case PlannerKind.weeklyAcademic:
        return PlannerDateHelper.weekKey(_anchorDate);
      case PlannerKind.daily:
        return PlannerDateHelper.dayKey(_anchorDate);
      case PlannerKind.monthly:
        return PlannerDateHelper.monthKey(_anchorDate);
      case PlannerKind.yearly:
        return PlannerDateHelper.yearKey(_anchorDate);
    }
  }

  String get _headerSubtitle {
    switch (_kind) {
      case PlannerKind.weeklyMinimal:
      case PlannerKind.weeklyDetailed:
      case PlannerKind.weeklyAcademic:
        final days = PlannerDateHelper.weekDays(_anchorDate);
        return '${DateFormat('MMM d').format(days.first)} – ${DateFormat('MMM d, yyyy').format(days.last)}';
      case PlannerKind.daily:
        return DateFormat('EEEE, MMMM d, yyyy').format(_anchorDate);
      case PlannerKind.monthly:
        return DateFormat('MMMM yyyy').format(_anchorDate);
      case PlannerKind.yearly:
        return 'Year ${_anchorDate.year}';
    }
  }

  Future<void> _loadCurrentEntry() async {
    setState(() => _loading = true);
    final existing = await widget.db.getPlannerEntry(
      widget.ownerUid,
      _kind,
      _currentDateKey,
    );
    if (existing != null) {
      _entry = existing;
    } else {
      _entry = PlannerEntryModel(
        id: _uuid.v4(),
        ownerUid: widget.ownerUid,
        kind: _kind,
        dateKey: _currentDateKey,
        title: '${_kind.label} ($_currentDateKey)',
        data: _defaultDataFor(_kind),
        strokes: const [],
        updatedAt: DateTime.now(),
      );
    }
    if (mounted) setState(() => _loading = false);
  }

  Map<String, dynamic> _defaultDataFor(PlannerKind kind) {
    return {
      'goals': <String>['', '', ''],
      'priorities': <String>['', '', ''],
      'tasks': <Map<String, dynamic>>[
        {'text': 'Review weekly research & study goals', 'done': false},
        {'text': 'Sync notes & backup library', 'done': false},
      ],
      'habits': <Map<String, dynamic>>[
        {'name': 'Deep Focus (2h)', 'days': List<bool>.filled(7, false)},
        {'name': 'Reading / Papers', 'days': List<bool>.filled(7, false)},
        {'name': 'Exercise / Walk', 'days': List<bool>.filled(7, false)},
      ],
      'days': <String, String>{},
      'hourly': <String, String>{},
      'academic': <String, String>{
        'Lectures': '',
        'Assignments': '',
        'Exams': '',
        'Research Work': '',
        'Reading Papers': '',
        'Laboratory Work': '',
        'Meetings': '',
        'Personal Commitments': '',
      },
      'deadlines': '',
      'reflection': '',
      'notes': '',
      'months': <String, String>{},
    };
  }

  Future<void> _saveEntry({
    Map<String, dynamic>? nextData,
    List<StrokeModel>? nextStrokes,
  }) async {
    final current = _entry;
    if (current == null) return;
    final updated = current.copyWith(
      data: nextData ?? current.data,
      strokes: nextStrokes ?? current.strokes,
      updatedAt: DateTime.now(),
      version: current.version + 1,
      syncStatus: SyncStatus.pending,
    );
    _entry = updated;
    await widget.db.upsertPlannerEntry(updated);
  }

  void _stepPeriod(int delta) {
    setState(() {
      switch (_kind) {
        case PlannerKind.weeklyMinimal:
        case PlannerKind.weeklyDetailed:
        case PlannerKind.weeklyAcademic:
          _anchorDate = _anchorDate.add(Duration(days: 7 * delta));
          break;
        case PlannerKind.daily:
          _anchorDate = _anchorDate.add(Duration(days: delta));
          break;
        case PlannerKind.monthly:
          _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
          break;
        case PlannerKind.yearly:
          _anchorDate = DateTime(_anchorDate.year + delta, 1, 1);
          break;
      }
    });
    _loadCurrentEntry();
  }

  Future<void> _pickAnchorDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _anchorDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
    );
    if (picked != null) {
      setState(() => _anchorDate = picked);
      await _loadCurrentEntry();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        // Top planner mode & date navigation bar
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: () => _stepPeriod(-1),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _pickAnchorDate,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _kind.label,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 18,
                            ),
                          ),
                          Text(
                            _headerSubtitle,
                            style: TextStyle(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Next',
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: () => _stepPeriod(1),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () {
                      setState(() => _anchorDate = DateTime.now());
                      _loadCurrentEntry();
                    },
                    child: const Text('Today'),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<PlannerKind>(
                    value: _kind,
                    underline: const SizedBox.shrink(),
                    items: PlannerKind.values
                        .map((k) => DropdownMenuItem(value: k, child: Text(k.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _kind = v);
                      _loadCurrentEntry();
                    },
                  ),
                  FilterChip(
                    avatar: Icon(
                      _handwritingOverlayMode
                          ? Icons.draw_rounded
                          : Icons.edit_note_rounded,
                      size: 16,
                    ),
                    label: Text(_handwritingOverlayMode
                        ? 'S Pen Ink Active'
                        : 'Write with S Pen'),
                    selected: _handwritingOverlayMode,
                    onSelected: (v) =>
                        setState(() => _handwritingOverlayMode = v),
                  ),
                  if (_handwritingOverlayMode) ...[
                    ChoiceChip(
                      label: const Text('Pen'),
                      selected: _canvasTool == CanvasTool.pen,
                      onSelected: (_) =>
                          setState(() => _canvasTool = CanvasTool.pen),
                    ),
                    ChoiceChip(
                      label: const Text('Eraser'),
                      selected: _canvasTool == CanvasTool.strokeEraser,
                      onSelected: (_) =>
                          setState(() => _canvasTool = CanvasTool.strokeEraser),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        // Body with interactive planner + S Pen vector overlay
        Expanded(
          child: _loading || _entry == null
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  children: [
                    SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: _buildPlannerLayout(),
                    ),
                    if (_handwritingOverlayMode || _entry!.strokes.isNotEmpty)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !_handwritingOverlayMode,
                          child: LayoutBuilder(
                            builder: (context, constraints) =>
                                HandwritingCanvasWidget(
                              width: constraints.maxWidth,
                              height: constraints.maxHeight,
                              paperType: PaperType.blank,
                              paperColor: Colors.transparent,
                              strokes: _entry!.strokes,
                              elements: const [],
                              activeTool: _canvasTool,
                              penType: widget.settings.defaultPenType,
                              penColor: _penColor,
                              penThickness: widget.settings.defaultPenThickness,
                              penOpacity: 1.0,
                              pressureResponse:
                                  widget.settings.pressureSensitivity,
                              smoothing: widget.settings.smoothing,
                              palmRejectionStylusOnly:
                                  widget.settings.palmRejectionStylusOnly,
                              autoShapeHoldEnabled:
                                  widget.settings.autoShapeHoldEnabled,
                              selectedShapeType: ShapeType.none,
                              lineStyle: StrokeLineStyle.solid,
                              accentColor: widget.settings.accent.color,
                              onChanged: (strokes, _) =>
                                  _saveEntry(nextStrokes: strokes),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildPlannerLayout() {
    switch (_kind) {
      case PlannerKind.weeklyMinimal:
        return _buildWeeklyMinimal();
      case PlannerKind.weeklyDetailed:
        return _buildWeeklyDetailed();
      case PlannerKind.weeklyAcademic:
        return _buildWeeklyAcademic();
      case PlannerKind.daily:
        return _buildDailyPlanner();
      case PlannerKind.monthly:
        return _buildMonthlyPlanner();
      case PlannerKind.yearly:
        return _buildYearlyPlanner();
    }
  }

  Widget _buildWeeklyMinimal() {
    final days = PlannerDateHelper.weekDays(_anchorDate);
    final dayNotes = Map<String, dynamic>.from(
        (_entry!.data['days'] as Map?) ?? <String, dynamic>{});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final d in days)
              SizedBox(
                width: 310,
                child: _sectionCard(
                  title: DateFormat('EEEE • MMM d').format(d),
                  child: TextFormField(
                    key: ValueKey('min_${_currentDateKey}_${d.weekday}'),
                    initialValue: dayNotes['${d.weekday}']?.toString() ?? '',
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'Plan your day...',
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (val) {
                      dayNotes['${d.weekday}'] = val;
                      final next = Map<String, dynamic>.from(_entry!.data);
                      next['days'] = dayNotes;
                      _saveEntry(nextData: next);
                    },
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildChecklistCard('Weekly Tasks & Priorities')),
            const SizedBox(width: 14),
            Expanded(child: _buildReflectionCard('Weekly Goals & Reflection')),
          ],
        ),
      ],
    );
  }

  Widget _buildWeeklyDetailed() {
    final days = PlannerDateHelper.weekDays(_anchorDate);
    final hourly = Map<String, dynamic>.from(
        (_entry!.data['hourly'] as Map?) ?? <String, dynamic>{});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 2, child: _buildChecklistCard('Top Priorities & Deadlines')),
            const SizedBox(width: 14),
            Expanded(flex: 3, child: _buildHabitTrackerCard()),
          ],
        ),
        const SizedBox(height: 16),
        _sectionCard(
          title: 'Hourly Time-Blocking Schedule (Mon – Sun)',
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const FixedColumnWidth(135),
              border: TableBorder.all(
                color: Theme.of(context).dividerColor,
              ),
              children: [
                TableRow(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('TIME', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    for (final d in days)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          DateFormat('EEE d').format(d),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
                for (int hour = 7; hour <= 20; hour++)
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text('${hour.toString().padLeft(2, '0')}:00'),
                      ),
                      for (final d in days)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: TextFormField(
                            key: ValueKey('hr_${_currentDateKey}_${d.weekday}_$hour'),
                            initialValue:
                                hourly['${d.weekday}_$hour']?.toString() ?? '',
                            decoration: const InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              filled: false,
                            ),
                            onChanged: (v) {
                              hourly['${d.weekday}_$hour'] = v;
                              final next = Map<String, dynamic>.from(_entry!.data);
                              next['hourly'] = hourly;
                              _saveEntry(nextData: next);
                            },
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWeeklyAcademic() {
    final academic = Map<String, dynamic>.from(
        (_entry!.data['academic'] as Map?) ?? <String, dynamic>{});
    const sections = [
      ('Lectures', Icons.school_outlined),
      ('Assignments', Icons.assignment_outlined),
      ('Exams', Icons.quiz_outlined),
      ('Research Work', Icons.science_outlined),
      ('Reading Papers', Icons.menu_book_outlined),
      ('Laboratory Work', Icons.biotech_outlined),
      ('Meetings', Icons.groups_outlined),
      ('Personal Commitments', Icons.favorite_outline),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final (label, icon) in sections)
              SizedBox(
                width: 310,
                child: _sectionCard(
                  title: label,
                  icon: icon,
                  child: TextFormField(
                    key: ValueKey('acad_${_currentDateKey}_$label'),
                    initialValue: academic[label]?.toString() ?? '',
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: 'Add $label notes or S Pen ink...',
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) {
                      academic[label] = v;
                      final next = Map<String, dynamic>.from(_entry!.data);
                      next['academic'] = academic;
                      _saveEntry(nextData: next);
                    },
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildChecklistCard('Weekly Action Checklist')),
            const SizedBox(width: 14),
            Expanded(child: _buildHabitTrackerCard()),
          ],
        ),
        const SizedBox(height: 16),
        _buildReflectionCard('Deadlines & Weekly Reflection'),
      ],
    );
  }

  Widget _buildDailyPlanner() {
    final hourly = Map<String, dynamic>.from(
        (_entry!.data['hourly'] as Map?) ?? <String, dynamic>{});
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: _sectionCard(
            title: 'Hourly Schedule (${DateFormat('EEEE, MMM d').format(_anchorDate)})',
            child: Column(
              children: [
                for (int h = 6; h <= 22; h++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 58,
                          child: Text(
                            '${h.toString().padLeft(2, '0')}:00',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('day_${_currentDateKey}_$h'),
                            initialValue: hourly['h_$h']?.toString() ?? '',
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'Schedule / Study session / Meeting...',
                            ),
                            onChanged: (v) {
                              hourly['h_$h'] = v;
                              final next = Map<String, dynamic>.from(_entry!.data);
                              next['hourly'] = hourly;
                              _saveEntry(nextData: next);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Column(
            children: [
              _buildChecklistCard('Top 3 Priorities & Tasks'),
              const SizedBox(height: 14),
              _buildReflectionCard('Personal Notes & Daily Reflection'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMonthlyPlanner() {
    final first = DateTime(_anchorDate.year, _anchorDate.month, 1);
    final daysInMonth = DateUtils.getDaysInMonth(_anchorDate.year, _anchorDate.month);
    final offset = first.weekday - 1;
    final dayMap = Map<String, dynamic>.from(
        (_entry!.data['days'] as Map?) ?? <String, dynamic>{});

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(
          title: DateFormat('MMMM yyyy').format(_anchorDate),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.05,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: offset + daysInMonth,
            itemBuilder: (ctx, idx) {
              if (idx < offset) return const SizedBox.shrink();
              final day = idx - offset + 1;
              return Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$day', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('m_${_currentDateKey}_$day'),
                        initialValue: dayMap['$day']?.toString() ?? '',
                        maxLines: 3,
                        style: const TextStyle(fontSize: 11),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: (v) {
                          dayMap['$day'] = v;
                          final next = Map<String, dynamic>.from(_entry!.data);
                          next['days'] = dayMap;
                          _saveEntry(nextData: next);
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildChecklistCard('Monthly Goals & Deadlines')),
            const SizedBox(width: 14),
            Expanded(child: _buildHabitTrackerCard()),
          ],
        ),
      ],
    );
  }

  Widget _buildYearlyPlanner() {
    final monthsData = Map<String, dynamic>.from(
        (_entry!.data['months'] as Map?) ?? <String, dynamic>{});
    const monthNames = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (int i = 0; i < 12; i++)
              SizedBox(
                width: 260,
                child: _sectionCard(
                  title: '${monthNames[i]} ${_anchorDate.year}',
                  child: TextFormField(
                    key: ValueKey('yr_${_currentDateKey}_$i'),
                    initialValue: monthsData['$i']?.toString() ?? '',
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'Milestones, research deadlines, goals...',
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) {
                      monthsData['$i'] = v;
                      final next = Map<String, dynamic>.from(_entry!.data);
                      next['months'] = monthsData;
                      _saveEntry(nextData: next);
                    },
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _buildReflectionCard('Annual Goals & Year-End Review'),
      ],
    );
  }

  Widget _buildChecklistCard(String title) {
    final tasks = ((_entry!.data['tasks'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    return _sectionCard(
      title: title,
      icon: Icons.check_circle_outline,
      trailing: IconButton(
        tooltip: 'Add Task',
        icon: const Icon(Icons.add_rounded, size: 18),
        onPressed: () {
          tasks.add({'text': '', 'done': false});
          final next = Map<String, dynamic>.from(_entry!.data);
          next['tasks'] = tasks;
          setState(() => _entry = _entry!.copyWith(data: next));
          _saveEntry(nextData: next);
        },
      ),
      child: Column(
        children: [
          for (int i = 0; i < tasks.length; i++)
            Row(
              children: [
                Checkbox(
                  value: tasks[i]['done'] == true,
                  onChanged: (v) {
                    tasks[i]['done'] = v ?? false;
                    final next = Map<String, dynamic>.from(_entry!.data);
                    next['tasks'] = tasks;
                    setState(() => _entry = _entry!.copyWith(data: next));
                    _saveEntry(nextData: next);
                  },
                ),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('t_${_currentDateKey}_$i'),
                    initialValue: tasks[i]['text']?.toString() ?? '',
                    decoration: const InputDecoration(
                      hintText: 'Task item...',
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) {
                      tasks[i]['text'] = v;
                      final next = Map<String, dynamic>.from(_entry!.data);
                      next['tasks'] = tasks;
                      _saveEntry(nextData: next);
                    },
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildHabitTrackerCard() {
    final habits = ((_entry!.data['habits'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    const dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return _sectionCard(
      title: 'Habit Tracker',
      icon: Icons.track_changes_outlined,
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: Text('Habit', style: TextStyle(fontWeight: FontWeight.w600))),
              for (final l in dayLetters)
                SizedBox(
                  width: 32,
                  child: Center(
                    child: Text(l, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  ),
                ),
            ],
          ),
          const Divider(),
          for (int h = 0; h < habits.length; h++)
            Row(
              children: [
                Expanded(
                  child: Text(
                    habits[h]['name']?.toString() ?? 'Habit',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (int d = 0; d < 7; d++)
                  SizedBox(
                    width: 32,
                    child: Checkbox(
                      visualDensity: VisualDensity.compact,
                      value: ((habits[h]['days'] as List?)?[d] == true),
                      onChanged: (v) {
                        final daysList = List<bool>.from(
                          (habits[h]['days'] as List?) ?? List<bool>.filled(7, false),
                        );
                        daysList[d] = v ?? false;
                        habits[h]['days'] = daysList;
                        final next = Map<String, dynamic>.from(_entry!.data);
                        next['habits'] = habits;
                        setState(() => _entry = _entry!.copyWith(data: next));
                        _saveEntry(nextData: next);
                      },
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildReflectionCard(String title) {
    return _sectionCard(
      title: title,
      icon: Icons.auto_stories_outlined,
      child: TextFormField(
        key: ValueKey('ref_$_currentDateKey'),
        initialValue: _entry!.data['reflection']?.toString() ?? '',
        maxLines: 5,
        decoration: const InputDecoration(
          hintText: 'Key takeaways, milestones, deadlines, reflections...',
          border: InputBorder.none,
          filled: false,
        ),
        onChanged: (v) {
          final next = Map<String, dynamic>.from(_entry!.data);
          next['reflection'] = v;
          _saveEntry(nextData: next);
        },
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required Widget child,
    IconData? icon,
    Widget? trailing,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 17, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
                if (trailing != null) trailing,
              ],
            ),
            const Divider(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}
