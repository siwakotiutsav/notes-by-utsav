import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import '../branding/app_branding.dart';
import '../theme/app_theme.dart';

/// Computes a deterministic SHA-256 hex digest for integrity verification.
String computeSha256(String input) {
  return sha256.convert(utf8.encode(input)).toString();
}

enum PaperType {
  blank('Blank'),
  ruled('Ruled'),
  wideRuled('Wide Ruled'),
  collegeRuled('College Ruled'),
  graph('Graph Paper'),
  dotGrid('Dot Grid'),
  cornell('Cornell Notes'),
  darkPaper('Dark Paper'),
  coloredPaper('Colored Paper'),
  musicStaff('Music Staff'),
  customPdf('Custom PDF');

  const PaperType(this.label);
  final String label;

  static PaperType fromName(String? name) => PaperType.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PaperType.ruled,
      );
}

enum PageSizePreset {
  a4('A4', 794, 1123),
  a5('A5', 559, 794),
  letter('Letter', 816, 1056),
  legal('Legal', 816, 1344),
  custom('Custom', 900, 1200);

  const PageSizePreset(this.label, this.portraitWidth, this.portraitHeight);
  final String label;
  final double portraitWidth;
  final double portraitHeight;

  static PageSizePreset fromName(String? name) =>
      PageSizePreset.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PageSizePreset.a4,
      );
}

enum PageOrientation {
  portrait('Portrait'),
  landscape('Landscape');

  const PageOrientation(this.label);
  final String label;

  static PageOrientation fromName(String? name) =>
      PageOrientation.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PageOrientation.portrait,
      );
}

enum PenType {
  ballpoint('Ballpoint Pen', Icons.edit_outlined),
  fountain('Fountain Pen', Icons.draw_outlined),
  brush('Brush Pen', Icons.brush_outlined),
  pencil('Pencil', Icons.create_outlined),
  mechanicalPencil('Mechanical Pencil', Icons.architecture_outlined),
  highlighter('Highlighter', Icons.highlight_outlined),
  calligraphy('Calligraphy Pen', Icons.history_edu_outlined),
  custom('Custom Pen', Icons.tune_outlined);

  const PenType(this.label, this.icon);
  final String label;
  final IconData icon;

  static PenType fromName(String? name) => PenType.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PenType.ballpoint,
      );
}

enum ShapeType {
  none,
  line,
  circle,
  ellipse,
  rectangle,
  triangle,
  arrow;

  static ShapeType fromName(String? name) => ShapeType.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ShapeType.none,
      );
}

enum StrokeLineStyle {
  solid('Solid'),
  dashed('Dashed'),
  dotted('Dotted');

  const StrokeLineStyle(this.label);
  final String label;

  static StrokeLineStyle fromName(String? name) =>
      StrokeLineStyle.values.firstWhere(
        (e) => e.name == name,
        orElse: () => StrokeLineStyle.solid,
      );
}

enum ToolbarPosition {
  top('Top'),
  bottom('Bottom'),
  left('Left'),
  right('Right');

  const ToolbarPosition(this.label);
  final String label;

  static ToolbarPosition fromName(String? name) =>
      ToolbarPosition.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ToolbarPosition.top,
      );
}

enum WritingHand {
  right('Right-handed'),
  left('Left-handed');

  const WritingHand(this.label);
  final String label;

  static WritingHand fromName(String? name) => WritingHand.values.firstWhere(
        (e) => e.name == name,
        orElse: () => WritingHand.right,
      );
}

enum BackupFrequency {
  manual('Manual only'),
  daily('Daily'),
  weekly('Weekly');

  const BackupFrequency(this.label);
  final String label;

  static BackupFrequency fromName(String? name) =>
      BackupFrequency.values.firstWhere(
        (e) => e.name == name,
        orElse: () => BackupFrequency.daily,
      );
}

enum SPenDoublePressAction {
  togglePenEraser('Toggle Pen / Eraser'),
  disabled('Disabled');

  const SPenDoublePressAction(this.label);
  final String label;

  static SPenDoublePressAction fromName(String? name) =>
      SPenDoublePressAction.values.firstWhere(
        (e) => e.name == name,
        orElse: () => SPenDoublePressAction.togglePenEraser,
      );
}

enum SyncStatus {
  synced,
  pending,
  syncing,
  conflict,
  error;

  static SyncStatus fromName(String? name) => SyncStatus.values.firstWhere(
        (e) => e.name == name,
        orElse: () => SyncStatus.pending,
      );
}

class PenPreset {
  const PenPreset({
    required this.id,
    required this.name,
    required this.penType,
    required this.colorValue,
    required this.thickness,
    this.opacity = 1.0,
    this.pressureResponse = 0.65,
    this.smoothing = 0.45,
  });

  final String id;
  final String name;
  final PenType penType;
  final int colorValue;
  final double thickness;
  final double opacity;
  final double pressureResponse;
  final double smoothing;

  Color get color => Color(colorValue);

  PenPreset copyWith({
    String? id,
    String? name,
    PenType? penType,
    int? colorValue,
    double? thickness,
    double? opacity,
    double? pressureResponse,
    double? smoothing,
  }) {
    return PenPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      penType: penType ?? this.penType,
      colorValue: colorValue ?? this.colorValue,
      thickness: thickness ?? this.thickness,
      opacity: opacity ?? this.opacity,
      pressureResponse: pressureResponse ?? this.pressureResponse,
      smoothing: smoothing ?? this.smoothing,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'penType': penType.name,
        'colorValue': colorValue,
        'thickness': thickness,
        'opacity': opacity,
        'pressureResponse': pressureResponse,
        'smoothing': smoothing,
      };

  factory PenPreset.fromJson(Map<String, dynamic> json) => PenPreset(
        id: json['id'] as String? ?? 'preset',
        name: json['name'] as String? ?? 'Pen',
        penType: PenType.fromName(json['penType'] as String?),
        colorValue: json['colorValue'] as int? ?? 0xFF1A1F36,
        thickness: (json['thickness'] as num?)?.toDouble() ?? 3.0,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        pressureResponse: (json['pressureResponse'] as num?)?.toDouble() ?? 0.65,
        smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.45,
      );

  /// Quick-swap 3-slot Favorites Pen Tray defaults (Slot 1 = smallest fine pen).
  static List<PenPreset> defaultFavoriteSlots() => const [
        PenPreset(
          id: 'fav_slot_1',
          name: 'Fine Black Pen',
          penType: PenType.fountain,
          colorValue: 0xFF141721,
          thickness: 1.8,
          pressureResponse: 0.70,
          smoothing: 0.45,
        ),
        PenPreset(
          id: 'fav_slot_2',
          name: 'Medium Blue Pen',
          penType: PenType.ballpoint,
          colorValue: 0xFF4E68F5,
          thickness: 3.0,
          pressureResponse: 0.45,
          smoothing: 0.40,
        ),
        PenPreset(
          id: 'fav_slot_3',
          name: 'Warm Highlighter',
          penType: PenType.highlighter,
          colorValue: 0xFFF7D154,
          thickness: 18.0,
          opacity: 0.36,
          pressureResponse: 0.15,
          smoothing: 0.55,
        ),
      ];

  static List<PenPreset> defaults() => defaultFavoriteSlots();
}

class AppSettings {
  /// Ordered pen width presets — index 0 (1.8) is the default smallest option.
  static const List<double> penThicknessPresets = [1.8, 3.0, 5.2];
  static double get defaultInitialPenThickness => penThicknessPresets.first;

  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.accent = BrandAccent.indigoSlate,
    this.density = UiDensity.standard,
    this.toolbarPosition = ToolbarPosition.top,
    this.writingHand = WritingHand.right,
    this.sidebarCollapsed = false,
    this.toolbarCollapsed = false,
    this.defaultPaperType = PaperType.ruled,
    this.defaultPaperColor = 0xFFFCFBF7,
    this.defaultPenType = PenType.fountain,
    this.defaultPenThickness = 1.8,
    this.pressureSensitivity = 0.70,
    this.smoothing = 0.45,
    this.palmRejectionStylusOnly = true,
    this.autoShapeHoldEnabled = true,
    this.autoCloudSync = true,
    this.cloudConsentGranted = false,
    this.backupFrequency = BackupFrequency.daily,
    this.appLockEnabled = false,
    this.hasCompletedOnboarding = false,
    this.aiAssistantEnabled = false,
    this.aiEndpointUrl = '',
    this.aiApiKey = '',
    this.aiModelName = '',
    this.favoritePens = const [],
    this.sPenDoublePressAction = SPenDoublePressAction.togglePenEraser,
    this.zoomWritingMagnification = 2.5,
    this.zoomWritingAutoAdvance = true,
    this.zoomWritingTextMode = false,
    this.googleDriveSyncEnabled = false,
    this.softKeyboardSuppressed = false,
    this.isZoomLocked = false,
    this.lockedScale = 1.0,
    this.syncFolderUri = '',
    this.syncFolderName = '',
    this.syncFolderProvider = '',
    this.wifiAutoSyncEnabled = true,
    this.defaultConversionFont = 'Inter',
    this.autoTextMode = false,
    this.settingsSchemaVersion = 2,
  });

  final ThemeMode themeMode;
  final BrandAccent accent;
  final UiDensity density;
  final ToolbarPosition toolbarPosition;
  final WritingHand writingHand;
  final bool sidebarCollapsed;
  final bool toolbarCollapsed;
  final PaperType defaultPaperType;
  final int defaultPaperColor;
  final PenType defaultPenType;
  final double defaultPenThickness;
  final double pressureSensitivity;
  final double smoothing;
  final bool palmRejectionStylusOnly;
  final bool autoShapeHoldEnabled;
  final bool autoCloudSync;
  final bool cloudConsentGranted;
  final BackupFrequency backupFrequency;
  final bool appLockEnabled;
  final bool hasCompletedOnboarding;
  final bool aiAssistantEnabled;
  final String aiEndpointUrl;
  final String aiApiKey;
  final String aiModelName;
  final List<PenPreset> favoritePens;
  final SPenDoublePressAction sPenDoublePressAction;
  final double zoomWritingMagnification;
  final bool zoomWritingAutoAdvance;
  final bool zoomWritingTextMode;
  final bool googleDriveSyncEnabled;
  final bool softKeyboardSuppressed;
  final bool isZoomLocked;
  final double lockedScale;
  final String syncFolderUri;
  final String syncFolderName;
  final String syncFolderProvider;
  final bool wifiAutoSyncEnabled;
  final String defaultConversionFont;
  final bool autoTextMode;
  final int settingsSchemaVersion;

  List<PenPreset> get effectiveFavoritePens {
    if (favoritePens.length == 3) return favoritePens;
    if (favoritePens.length > 3) return favoritePens.sublist(0, 3);
    final defaults = PenPreset.defaultFavoriteSlots();
    if (favoritePens.isEmpty) return defaults;
    return [
      ...favoritePens,
      ...defaults.sublist(favoritePens.length),
    ];
  }

  AppSettings copyWith({
    ThemeMode? themeMode,
    BrandAccent? accent,
    UiDensity? density,
    ToolbarPosition? toolbarPosition,
    WritingHand? writingHand,
    bool? sidebarCollapsed,
    bool? toolbarCollapsed,
    PaperType? defaultPaperType,
    int? defaultPaperColor,
    PenType? defaultPenType,
    double? defaultPenThickness,
    double? pressureSensitivity,
    double? smoothing,
    bool? palmRejectionStylusOnly,
    bool? autoShapeHoldEnabled,
    bool? autoCloudSync,
    bool? cloudConsentGranted,
    BackupFrequency? backupFrequency,
    bool? appLockEnabled,
    bool? hasCompletedOnboarding,
    bool? aiAssistantEnabled,
    String? aiEndpointUrl,
    String? aiApiKey,
    String? aiModelName,
    List<PenPreset>? favoritePens,
    SPenDoublePressAction? sPenDoublePressAction,
    double? zoomWritingMagnification,
    bool? zoomWritingAutoAdvance,
    bool? zoomWritingTextMode,
    bool? googleDriveSyncEnabled,
    bool? softKeyboardSuppressed,
    bool? isZoomLocked,
    double? lockedScale,
    String? syncFolderUri,
    String? syncFolderName,
    String? syncFolderProvider,
    bool? wifiAutoSyncEnabled,
    String? defaultConversionFont,
    bool? autoTextMode,
    int? settingsSchemaVersion,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      accent: accent ?? this.accent,
      density: density ?? this.density,
      toolbarPosition: toolbarPosition ?? this.toolbarPosition,
      writingHand: writingHand ?? this.writingHand,
      sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
      toolbarCollapsed: toolbarCollapsed ?? this.toolbarCollapsed,
      defaultPaperType: defaultPaperType ?? this.defaultPaperType,
      defaultPaperColor: defaultPaperColor ?? this.defaultPaperColor,
      defaultPenType: defaultPenType ?? this.defaultPenType,
      defaultPenThickness: defaultPenThickness ?? this.defaultPenThickness,
      pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
      smoothing: smoothing ?? this.smoothing,
      palmRejectionStylusOnly:
          palmRejectionStylusOnly ?? this.palmRejectionStylusOnly,
      autoShapeHoldEnabled: autoShapeHoldEnabled ?? this.autoShapeHoldEnabled,
      autoCloudSync: autoCloudSync ?? this.autoCloudSync,
      cloudConsentGranted: cloudConsentGranted ?? this.cloudConsentGranted,
      backupFrequency: backupFrequency ?? this.backupFrequency,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      hasCompletedOnboarding:
          hasCompletedOnboarding ?? this.hasCompletedOnboarding,
      aiAssistantEnabled: aiAssistantEnabled ?? this.aiAssistantEnabled,
      aiEndpointUrl: aiEndpointUrl ?? this.aiEndpointUrl,
      aiApiKey: aiApiKey ?? this.aiApiKey,
      aiModelName: aiModelName ?? this.aiModelName,
      favoritePens: favoritePens ?? this.favoritePens,
      sPenDoublePressAction:
          sPenDoublePressAction ?? this.sPenDoublePressAction,
      zoomWritingMagnification:
          zoomWritingMagnification ?? this.zoomWritingMagnification,
      zoomWritingAutoAdvance:
          zoomWritingAutoAdvance ?? this.zoomWritingAutoAdvance,
      zoomWritingTextMode: zoomWritingTextMode ?? this.zoomWritingTextMode,
      googleDriveSyncEnabled:
          googleDriveSyncEnabled ?? this.googleDriveSyncEnabled,
      softKeyboardSuppressed:
          softKeyboardSuppressed ?? this.softKeyboardSuppressed,
      isZoomLocked: isZoomLocked ?? this.isZoomLocked,
      lockedScale: lockedScale ?? this.lockedScale,
      syncFolderUri: syncFolderUri ?? this.syncFolderUri,
      syncFolderName: syncFolderName ?? this.syncFolderName,
      syncFolderProvider: syncFolderProvider ?? this.syncFolderProvider,
      wifiAutoSyncEnabled: wifiAutoSyncEnabled ?? this.wifiAutoSyncEnabled,
      defaultConversionFont:
          defaultConversionFont ?? this.defaultConversionFont,
      autoTextMode: autoTextMode ?? this.autoTextMode,
      settingsSchemaVersion:
          settingsSchemaVersion ?? this.settingsSchemaVersion,
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
        'themeMode': themeMode.name,
        'accent': accent.name,
        'density': density.name,
        'toolbarPosition': toolbarPosition.name,
        'writingHand': writingHand.name,
        'sidebarCollapsed': sidebarCollapsed,
        'toolbarCollapsed': toolbarCollapsed,
        'defaultPaperType': defaultPaperType.name,
        'defaultPaperColor': defaultPaperColor,
        'defaultPenType': defaultPenType.name,
        'defaultPenThickness': defaultPenThickness,
        'pressureSensitivity': pressureSensitivity,
        'smoothing': smoothing,
        'palmRejectionStylusOnly': palmRejectionStylusOnly,
        'autoShapeHoldEnabled': autoShapeHoldEnabled,
        'autoCloudSync': autoCloudSync,
        'cloudConsentGranted': cloudConsentGranted,
        'backupFrequency': backupFrequency.name,
        'appLockEnabled': appLockEnabled,
        'hasCompletedOnboarding': hasCompletedOnboarding,
        'aiAssistantEnabled': aiAssistantEnabled,
        'aiEndpointUrl': aiEndpointUrl,
        if (includeSecrets) 'aiApiKey': aiApiKey,
        'aiModelName': aiModelName,
        'favoritePens': effectiveFavoritePens.map((e) => e.toJson()).toList(),
        'sPenDoublePressAction': sPenDoublePressAction.name,
        'zoomWritingMagnification': zoomWritingMagnification,
        'zoomWritingAutoAdvance': zoomWritingAutoAdvance,
        'zoomWritingTextMode': zoomWritingTextMode,
        'googleDriveSyncEnabled': googleDriveSyncEnabled,
        'softKeyboardSuppressed': softKeyboardSuppressed,
        'isZoomLocked': isZoomLocked,
        'lockedScale': lockedScale,
        'syncFolderUri': syncFolderUri,
        'syncFolderName': syncFolderName,
        'syncFolderProvider': syncFolderProvider,
        'wifiAutoSyncEnabled': wifiAutoSyncEnabled,
        'defaultConversionFont': defaultConversionFont,
        'autoTextMode': autoTextMode,
        'settingsSchemaVersion': settingsSchemaVersion,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final modeName = json['themeMode'] as String?;
    final mode = ThemeMode.values.firstWhere(
      (e) => e.name == modeName,
      orElse: () => ThemeMode.system,
    );
    final rawPens = json['favoritePens'] as List<dynamic>?;
    return AppSettings(
      themeMode: mode,
      accent: BrandAccent.fromName(json['accent'] as String?),
      density: UiDensity.fromName(json['density'] as String?),
      toolbarPosition:
          ToolbarPosition.fromName(json['toolbarPosition'] as String?),
      writingHand: WritingHand.fromName(json['writingHand'] as String?),
      sidebarCollapsed: json['sidebarCollapsed'] as bool? ?? false,
      toolbarCollapsed: json['toolbarCollapsed'] as bool? ?? false,
      defaultPaperType:
          PaperType.fromName(json['defaultPaperType'] as String?),
      defaultPaperColor: json['defaultPaperColor'] as int? ?? 0xFFFCFBF7,
      defaultPenType: PenType.fromName(json['defaultPenType'] as String?),
      defaultPenThickness:
          (json['defaultPenThickness'] as num?)?.toDouble() ??
              defaultInitialPenThickness,
      pressureSensitivity:
          (json['pressureSensitivity'] as num?)?.toDouble() ?? 0.70,
      smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.45,
      // v1.2.2 migration: enable strict S Pen-only palm rejection by default on
      // fresh installs and upgrades from schema v1 (<= v1.2.1), while honoring
      // explicit user toggles saved in schema v2+.
      palmRejectionStylusOnly:
          ((json['settingsSchemaVersion'] as num?)?.toInt() ?? 1) < 2
              ? true
              : (json['palmRejectionStylusOnly'] as bool? ?? true),
      autoShapeHoldEnabled: json['autoShapeHoldEnabled'] as bool? ?? true,
      autoCloudSync: json['autoCloudSync'] as bool? ?? true,
      cloudConsentGranted: json['cloudConsentGranted'] as bool? ?? false,
      backupFrequency:
          BackupFrequency.fromName(json['backupFrequency'] as String?),
      appLockEnabled: json['appLockEnabled'] as bool? ?? false,
      hasCompletedOnboarding: json['hasCompletedOnboarding'] as bool? ?? false,
      aiAssistantEnabled: json['aiAssistantEnabled'] as bool? ?? false,
      aiEndpointUrl: json['aiEndpointUrl'] as String? ?? '',
      aiApiKey: json['aiApiKey'] as String? ?? '',
      aiModelName: json['aiModelName'] as String? ?? '',
      favoritePens: rawPens
              ?.map((e) => PenPreset.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList() ??
          PenPreset.defaults(),
      sPenDoublePressAction: SPenDoublePressAction.fromName(
          json['sPenDoublePressAction'] as String?),
      zoomWritingMagnification:
          (json['zoomWritingMagnification'] as num?)?.toDouble() ?? 2.5,
      zoomWritingAutoAdvance: json['zoomWritingAutoAdvance'] as bool? ?? true,
      zoomWritingTextMode: json['zoomWritingTextMode'] as bool? ?? false,
      googleDriveSyncEnabled: json['googleDriveSyncEnabled'] as bool? ?? false,
      softKeyboardSuppressed: json['softKeyboardSuppressed'] as bool? ?? false,
      isZoomLocked: json['isZoomLocked'] as bool? ?? false,
      lockedScale:
          ((json['lockedScale'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 5.0),
      syncFolderUri: json['syncFolderUri'] as String? ?? '',
      syncFolderName: json['syncFolderName'] as String? ?? '',
      syncFolderProvider: json['syncFolderProvider'] as String? ?? '',
      wifiAutoSyncEnabled: json['wifiAutoSyncEnabled'] as bool? ?? true,
      defaultConversionFont: BundledConversionFonts.sanitize(
        json['defaultConversionFont'] as String?,
      ),
      autoTextMode: json['autoTextMode'] as bool? ?? false,
      settingsSchemaVersion: 2,
    );
  }
}

class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.tilt = 0.0,
    this.orientation = 0.0,
    this.timestampMs = 0,
  });

  final double x;
  final double y;
  final double pressure;
  final double tilt;
  final double orientation;
  final int timestampMs;

  Offset get offset => Offset(x, y);

  StrokePoint translate(double dx, double dy) => StrokePoint(
        x: x + dx,
        y: y + dy,
        pressure: pressure,
        tilt: tilt,
        orientation: orientation,
        timestampMs: timestampMs,
      );

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'p': pressure,
        't': tilt,
        'o': orientation,
        'ts': timestampMs,
      };

  factory StrokePoint.fromJson(Map<String, dynamic> json) => StrokePoint(
        x: (json['x'] as num).toDouble(),
        y: (json['y'] as num).toDouble(),
        pressure: (json['p'] as num?)?.toDouble() ?? 0.5,
        tilt: (json['t'] as num?)?.toDouble() ?? 0.0,
        orientation: (json['o'] as num?)?.toDouble() ?? 0.0,
        timestampMs: (json['ts'] as num?)?.toInt() ?? 0,
      );
}

class StrokeModel {
  const StrokeModel({
    required this.id,
    required this.penType,
    required this.colorValue,
    required this.width,
    required this.points,
    this.opacity = 1.0,
    this.pressureResponse = 0.65,
    this.smoothing = 0.45,
    this.shapeType = ShapeType.none,
    this.lineStyle = StrokeLineStyle.solid,
    this.fillColorValue,
    this.createdAtMs = 0,
    this.groupId,
  });

  final String id;
  final PenType penType;
  final int colorValue;
  final double width;
  final List<StrokePoint> points;
  final double opacity;
  final double pressureResponse;
  final double smoothing;
  final ShapeType shapeType;
  final StrokeLineStyle lineStyle;
  final int? fillColorValue;
  final int createdAtMs;
  final String? groupId;

  Color get color => Color(colorValue).withValues(alpha: opacity);

  Rect get bounds {
    if (points.isEmpty) return Rect.zero;
    double minX = points.first.x;
    double maxX = points.first.x;
    double minY = points.first.y;
    double maxY = points.first.y;
    for (final p in points) {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }
    final pad = width + 4;
    return Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  StrokeModel copyWith({
    String? id,
    PenType? penType,
    int? colorValue,
    double? width,
    List<StrokePoint>? points,
    double? opacity,
    double? pressureResponse,
    double? smoothing,
    ShapeType? shapeType,
    StrokeLineStyle? lineStyle,
    int? fillColorValue,
    int? createdAtMs,
    String? groupId,
  }) {
    return StrokeModel(
      id: id ?? this.id,
      penType: penType ?? this.penType,
      colorValue: colorValue ?? this.colorValue,
      width: width ?? this.width,
      points: points ?? this.points,
      opacity: opacity ?? this.opacity,
      pressureResponse: pressureResponse ?? this.pressureResponse,
      smoothing: smoothing ?? this.smoothing,
      shapeType: shapeType ?? this.shapeType,
      lineStyle: lineStyle ?? this.lineStyle,
      fillColorValue: fillColorValue ?? this.fillColorValue,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      groupId: groupId ?? this.groupId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'penType': penType.name,
        'colorValue': colorValue,
        'width': width,
        'opacity': opacity,
        'pressureResponse': pressureResponse,
        'smoothing': smoothing,
        'shapeType': shapeType.name,
        'lineStyle': lineStyle.name,
        'fillColorValue': fillColorValue,
        'createdAtMs': createdAtMs,
        'groupId': groupId,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory StrokeModel.fromJson(Map<String, dynamic> json) => StrokeModel(
        id: json['id'] as String,
        penType: PenType.fromName(json['penType'] as String?),
        colorValue: json['colorValue'] as int? ?? 0xFF141721,
        width: (json['width'] as num?)?.toDouble() ?? 2.8,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        pressureResponse: (json['pressureResponse'] as num?)?.toDouble() ?? 0.65,
        smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.45,
        shapeType: ShapeType.fromName(json['shapeType'] as String?),
        lineStyle: StrokeLineStyle.fromName(json['lineStyle'] as String?),
        fillColorValue: json['fillColorValue'] as int?,
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        groupId: json['groupId'] as String?,
        points: (json['points'] as List<dynamic>? ?? const [])
            .map((e) => StrokePoint.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

enum PageElementType {
  textBox,
  image,
  stickyNote,
  equation,
  hyperlink,
  internalLink,
  checklist;

  static PageElementType fromName(String? name) =>
      PageElementType.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PageElementType.textBox,
      );
}

class ChecklistItem {
  const ChecklistItem({required this.text, this.checked = false});
  final String text;
  final bool checked;

  ChecklistItem copyWith({String? text, bool? checked}) =>
      ChecklistItem(text: text ?? this.text, checked: checked ?? this.checked);

  Map<String, dynamic> toJson() => {'text': text, 'checked': checked};

  factory ChecklistItem.fromJson(Map<String, dynamic> json) => ChecklistItem(
        text: json['text'] as String? ?? '',
        checked: json['checked'] as bool? ?? false,
      );
}

class PageElementModel {
  const PageElementModel({
    required this.id,
    required this.type,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0.0,
    this.text = '',
    this.fontFamily = 'Sans',
    this.fontSize = 16.0,
    this.colorValue = 0xFF141721,
    this.backgroundColorValue = 0x00000000,
    this.isBold = false,
    this.isItalic = false,
    this.isUnderline = false,
    this.imagePath,
    this.latex,
    this.url,
    this.targetNotebookId,
    this.targetPageIndex,
    this.groupId,
    this.checklistItems = const [],
    this.alternateCandidates = const [],
  });

  final String id;
  final PageElementType type;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
  final String text;
  final String fontFamily;
  final double fontSize;
  final int colorValue;
  final int backgroundColorValue;
  final bool isBold;
  final bool isItalic;
  final bool isUnderline;
  final String? imagePath;
  final String? latex;
  final String? url;
  final String? targetNotebookId;
  final int? targetPageIndex;
  final String? groupId;
  final List<ChecklistItem> checklistItems;
  final List<String> alternateCandidates;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  PageElementModel copyWith({
    String? id,
    PageElementType? type,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    String? text,
    String? fontFamily,
    double? fontSize,
    int? colorValue,
    int? backgroundColorValue,
    bool? isBold,
    bool? isItalic,
    bool? isUnderline,
    String? imagePath,
    String? latex,
    String? url,
    String? targetNotebookId,
    int? targetPageIndex,
    String? groupId,
    List<ChecklistItem>? checklistItems,
    List<String>? alternateCandidates,
  }) {
    return PageElementModel(
      id: id ?? this.id,
      type: type ?? this.type,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      text: text ?? this.text,
      fontFamily: fontFamily != null
          ? BundledConversionFonts.sanitize(fontFamily)
          : BundledConversionFonts.sanitize(this.fontFamily),
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
      isBold: isBold ?? this.isBold,
      isItalic: isItalic ?? this.isItalic,
      isUnderline: isUnderline ?? this.isUnderline,
      imagePath: imagePath ?? this.imagePath,
      latex: latex ?? this.latex,
      url: url ?? this.url,
      targetNotebookId: targetNotebookId ?? this.targetNotebookId,
      targetPageIndex: targetPageIndex ?? this.targetPageIndex,
      groupId: groupId ?? this.groupId,
      checklistItems: checklistItems ?? this.checklistItems,
      alternateCandidates: alternateCandidates ?? this.alternateCandidates,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'rotation': rotation,
        'text': text,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'colorValue': colorValue,
        'backgroundColorValue': backgroundColorValue,
        'isBold': isBold,
        'isItalic': isItalic,
        'isUnderline': isUnderline,
        'imagePath': imagePath,
        'latex': latex,
        'url': url,
        'targetNotebookId': targetNotebookId,
        'targetPageIndex': targetPageIndex,
        'groupId': groupId,
        'checklistItems': checklistItems.map((e) => e.toJson()).toList(),
        'alternateCandidates': alternateCandidates,
      };

  factory PageElementModel.fromJson(Map<String, dynamic> json) =>
      PageElementModel(
        id: json['id'] as String,
        type: PageElementType.fromName(json['type'] as String?),
        x: (json['x'] as num?)?.toDouble() ?? 40,
        y: (json['y'] as num?)?.toDouble() ?? 40,
        width: (json['width'] as num?)?.toDouble() ?? 240,
        height: (json['height'] as num?)?.toDouble() ?? 100,
        rotation: (json['rotation'] as num?)?.toDouble() ?? 0.0,
        text: json['text'] as String? ?? '',
        fontFamily: json['fontFamily'] as String? ?? 'Sans',
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
        colorValue: json['colorValue'] as int? ?? 0xFF141721,
        backgroundColorValue: json['backgroundColorValue'] as int? ?? 0,
        isBold: json['isBold'] as bool? ?? false,
        isItalic: json['isItalic'] as bool? ?? false,
        isUnderline: json['isUnderline'] as bool? ?? false,
        imagePath: json['imagePath'] as String?,
        latex: json['latex'] as String?,
        url: json['url'] as String?,
        targetNotebookId: json['targetNotebookId'] as String?,
        targetPageIndex: (json['targetPageIndex'] as num?)?.toInt(),
        groupId: json['groupId'] as String?,
        checklistItems: (json['checklistItems'] as List<dynamic>? ?? const [])
            .map((e) =>
                ChecklistItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        alternateCandidates:
            (json['alternateCandidates'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
      );
}

class FolderModel {
  const FolderModel({
    required this.id,
    required this.name,
    required this.ownerUid,
    required this.createdAt,
    required this.updatedAt,
    this.parentId,
    this.colorValue = 0xFF4E68F5,
    this.version = 1,
    this.deletedAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String name;
  final String ownerUid;
  final String? parentId;
  final int colorValue;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int version;
  final DateTime? deletedAt;
  final SyncStatus syncStatus;

  FolderModel copyWith({
    String? name,
    String? ownerUid,
    String? parentId,
    int? colorValue,
    DateTime? updatedAt,
    int? version,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    SyncStatus? syncStatus,
  }) =>
      FolderModel(
        id: id,
        name: name ?? this.name,
        ownerUid: ownerUid ?? this.ownerUid,
        parentId: parentId ?? this.parentId,
        colorValue: colorValue ?? this.colorValue,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        version: version ?? this.version,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        syncStatus: syncStatus ?? this.syncStatus,
      );

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'name': name,
        'owner_uid': ownerUid,
        'parent_id': parentId,
        'color_value': colorValue,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'version': version,
        'deleted_at': deletedAt?.toIso8601String(),
        'sync_status': syncStatus.name,
      };

  factory FolderModel.fromDbMap(Map<String, dynamic> m) => FolderModel(
        id: m['id'] as String,
        name: m['name'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        parentId: m['parent_id'] as String?,
        colorValue: m['color_value'] as int? ?? 0xFF4E68F5,
        createdAt: DateTime.parse(m['created_at'] as String),
        updatedAt: DateTime.parse(m['updated_at'] as String),
        version: m['version'] as int? ?? 1,
        deletedAt: m['deleted_at'] != null
            ? DateTime.parse(m['deleted_at'] as String)
            : null,
        syncStatus: SyncStatus.fromName(m['sync_status'] as String?),
      );
}

class NotebookModel {
  const NotebookModel({
    required this.id,
    required this.title,
    required this.ownerUid,
    required this.createdAt,
    required this.updatedAt,
    this.folderId,
    this.coverId = 'obsidian_grid',
    this.coverColorValue = 0xFF1E2440,
    this.customCoverPath,
    this.isFavorite = false,
    this.isQuickNote = false,
    this.isPdfDocument = false,
    this.sourcePdfPath,
    this.tags = const [],
    this.pageSize = PageSizePreset.a4,
    this.orientation = PageOrientation.portrait,
    this.defaultPaperType = PaperType.ruled,
    this.defaultPaperColorValue = 0xFFFCFBF7,
    this.defaultTemplateId,
    this.pageCount = 1,
    this.version = 1,
    this.deletedAt,
    this.syncStatus = SyncStatus.pending,
    this.checksum = '',
  });

  final String id;
  final String title;
  final String ownerUid;
  final String? folderId;
  final String coverId;
  final int coverColorValue;
  final String? customCoverPath;
  final bool isFavorite;
  final bool isQuickNote;
  final bool isPdfDocument;
  final String? sourcePdfPath;
  final List<String> tags;
  final PageSizePreset pageSize;
  final PageOrientation orientation;
  final PaperType defaultPaperType;
  final int defaultPaperColorValue;
  final String? defaultTemplateId;
  final int pageCount;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int version;
  final DateTime? deletedAt;
  final SyncStatus syncStatus;
  final String checksum;

  bool get isDeleted => deletedAt != null;

  NotebookModel copyWith({
    String? title,
    String? ownerUid,
    String? folderId,
    bool clearFolderId = false,
    String? coverId,
    int? coverColorValue,
    String? customCoverPath,
    bool? isFavorite,
    bool? isQuickNote,
    bool? isPdfDocument,
    String? sourcePdfPath,
    List<String>? tags,
    PageSizePreset? pageSize,
    PageOrientation? orientation,
    PaperType? defaultPaperType,
    int? defaultPaperColorValue,
    String? defaultTemplateId,
    int? pageCount,
    DateTime? updatedAt,
    int? version,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    SyncStatus? syncStatus,
    String? checksum,
  }) {
    return NotebookModel(
      id: id,
      title: title ?? this.title,
      ownerUid: ownerUid ?? this.ownerUid,
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      coverId: coverId ?? this.coverId,
      coverColorValue: coverColorValue ?? this.coverColorValue,
      customCoverPath: customCoverPath ?? this.customCoverPath,
      isFavorite: isFavorite ?? this.isFavorite,
      isQuickNote: isQuickNote ?? this.isQuickNote,
      isPdfDocument: isPdfDocument ?? this.isPdfDocument,
      sourcePdfPath: sourcePdfPath ?? this.sourcePdfPath,
      tags: tags ?? this.tags,
      pageSize: pageSize ?? this.pageSize,
      orientation: orientation ?? this.orientation,
      defaultPaperType: defaultPaperType ?? this.defaultPaperType,
      defaultPaperColorValue:
          defaultPaperColorValue ?? this.defaultPaperColorValue,
      defaultTemplateId: defaultTemplateId ?? this.defaultTemplateId,
      pageCount: pageCount ?? this.pageCount,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      version: version ?? this.version,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      syncStatus: syncStatus ?? this.syncStatus,
      checksum: checksum ?? this.checksum,
    );
  }

  String computeContentChecksum() {
    return computeSha256(jsonEncode({
      'id': id,
      'title': title,
      'folderId': folderId,
      'coverId': coverId,
      'coverColorValue': coverColorValue,
      'isFavorite': isFavorite,
      'tags': tags,
      'pageSize': pageSize.name,
      'orientation': orientation.name,
      'defaultPaperType': defaultPaperType.name,
      'defaultPaperColorValue': defaultPaperColorValue,
      'defaultTemplateId': defaultTemplateId,
      'pageCount': pageCount,
      'deletedAt': deletedAt?.toIso8601String(),
    }));
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'title': title,
        'owner_uid': ownerUid,
        'folder_id': folderId,
        'cover_id': coverId,
        'cover_color_value': coverColorValue,
        'custom_cover_path': customCoverPath,
        'is_favorite': isFavorite ? 1 : 0,
        'is_quick_note': isQuickNote ? 1 : 0,
        'is_pdf_document': isPdfDocument ? 1 : 0,
        'source_pdf_path': sourcePdfPath,
        'tags_json': jsonEncode(tags),
        'page_size': pageSize.name,
        'orientation': orientation.name,
        'default_paper_type': defaultPaperType.name,
        'default_paper_color': defaultPaperColorValue,
        'default_template_id': defaultTemplateId,
        'page_count': pageCount,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'version': version,
        'deleted_at': deletedAt?.toIso8601String(),
        'sync_status': syncStatus.name,
        'checksum': checksum.isEmpty ? computeContentChecksum() : checksum,
      };

  factory NotebookModel.fromDbMap(Map<String, dynamic> m) => NotebookModel(
        id: m['id'] as String,
        title: m['title'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        folderId: m['folder_id'] as String?,
        coverId: m['cover_id'] as String? ?? 'obsidian_grid',
        coverColorValue: m['cover_color_value'] as int? ?? 0xFF1E2440,
        customCoverPath: m['custom_cover_path'] as String?,
        isFavorite: (m['is_favorite'] as int? ?? 0) == 1,
        isQuickNote: (m['is_quick_note'] as int? ?? 0) == 1,
        isPdfDocument: (m['is_pdf_document'] as int? ?? 0) == 1,
        sourcePdfPath: m['source_pdf_path'] as String?,
        tags: (jsonDecode(m['tags_json'] as String? ?? '[]') as List<dynamic>)
            .map((e) => e.toString())
            .toList(),
        pageSize: PageSizePreset.fromName(m['page_size'] as String?),
        orientation: PageOrientation.fromName(m['orientation'] as String?),
        defaultPaperType:
            PaperType.fromName(m['default_paper_type'] as String?),
        defaultPaperColorValue: m['default_paper_color'] as int? ?? 0xFFFCFBF7,
        defaultTemplateId: m['default_template_id'] as String?,
        pageCount: m['page_count'] as int? ?? 1,
        createdAt: DateTime.parse(m['created_at'] as String),
        updatedAt: DateTime.parse(m['updated_at'] as String),
        version: m['version'] as int? ?? 1,
        deletedAt: m['deleted_at'] != null
            ? DateTime.parse(m['deleted_at'] as String)
            : null,
        syncStatus: SyncStatus.fromName(m['sync_status'] as String?),
        checksum: m['checksum'] as String? ?? '',
      );
}

class VectorShapeModel {
  const VectorShapeModel({
    required this.id,
    required this.type,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0.0,
    this.strokeColorValue = 0xFF1A2347,
    this.fillColorValue,
    this.strokeWidth = 2.6,
    this.lineStyle = StrokeLineStyle.solid,
    this.hasArrowhead = false,
    this.startOffset,
    this.endOffset,
  });

  final String id;
  final ShapeType type;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
  final int strokeColorValue;
  final int? fillColorValue;
  final double strokeWidth;
  final StrokeLineStyle lineStyle;
  final bool hasArrowhead;
  // Optional exact endpoints in page coordinates for lines/arrows.
  final Offset? startOffset;
  final Offset? endOffset;

  Rect get rect => Rect.fromLTWH(x, y, width, height);
  Color get strokeColor => Color(strokeColorValue);
  Color? get fillColor => fillColorValue != null ? Color(fillColorValue!) : null;

  VectorShapeModel copyWith({
    String? id,
    ShapeType? type,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? strokeColorValue,
    int? fillColorValue,
    bool clearFill = false,
    double? strokeWidth,
    StrokeLineStyle? lineStyle,
    bool? hasArrowhead,
    Offset? startOffset,
    Offset? endOffset,
  }) {
    return VectorShapeModel(
      id: id ?? this.id,
      type: type ?? this.type,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      strokeColorValue: strokeColorValue ?? this.strokeColorValue,
      fillColorValue: clearFill ? null : (fillColorValue ?? this.fillColorValue),
      strokeWidth: strokeWidth ?? this.strokeWidth,
      lineStyle: lineStyle ?? this.lineStyle,
      hasArrowhead: hasArrowhead ?? this.hasArrowhead,
      startOffset: startOffset ?? this.startOffset,
      endOffset: endOffset ?? this.endOffset,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'rotation': rotation,
        'strokeColorValue': strokeColorValue,
        'fillColorValue': fillColorValue,
        'strokeWidth': strokeWidth,
        'lineStyle': lineStyle.name,
        'hasArrowhead': hasArrowhead,
        if (startOffset != null) 'startX': startOffset!.dx,
        if (startOffset != null) 'startY': startOffset!.dy,
        if (endOffset != null) 'endX': endOffset!.dx,
        if (endOffset != null) 'endY': endOffset!.dy,
      };

  factory VectorShapeModel.fromJson(Map<String, dynamic> json) {
    final sx = (json['startX'] as num?)?.toDouble();
    final sy = (json['startY'] as num?)?.toDouble();
    final ex = (json['endX'] as num?)?.toDouble();
    final ey = (json['endY'] as num?)?.toDouble();
    return VectorShapeModel(
      id: json['id'] as String? ?? '',
      type: ShapeType.fromName(json['type'] as String?),
      x: (json['x'] as num?)?.toDouble() ?? 0,
      y: (json['y'] as num?)?.toDouble() ?? 0,
      width: (json['width'] as num?)?.toDouble() ?? 100,
      height: (json['height'] as num?)?.toDouble() ?? 100,
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
      strokeColorValue: json['strokeColorValue'] as int? ?? 0xFF1A2347,
      fillColorValue: json['fillColorValue'] as int?,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2.6,
      lineStyle: StrokeLineStyle.fromName(json['lineStyle'] as String?),
      hasArrowhead: json['hasArrowhead'] as bool? ?? false,
      startOffset: (sx != null && sy != null) ? Offset(sx, sy) : null,
      endOffset: (ex != null && ey != null) ? Offset(ex, ey) : null,
    );
  }
}

/// Supported bundled offline font families for converted text.
class BundledConversionFonts {
  BundledConversionFonts._();

  static const String inter = 'Inter';
  static const String patrickHand = 'PatrickHand';
  static const String jetBrainsMono = 'JetBrainsMono';

  static const List<({String family, String label})> all = [
    (family: inter, label: 'Inter (Clean Sans)'),
    (family: patrickHand, label: 'Patrick Hand (Print)'),
    (family: jetBrainsMono, label: 'JetBrains Mono (Code/Math)'),
  ];

  static const Set<String> _validFamilies = {inter, patrickHand, jetBrainsMono};

  /// Guarantees every converted `TextBoxItem` uses a bundled offline font,
  /// defaulting safely to `'Inter'` if [family] is null, empty, or invalid.
  static String sanitize(String? family) {
    if (family != null && _validFamilies.contains(family)) {
      return family;
    }
    return inter;
  }

  static String nextFamily(String current) {
    final safe = sanitize(current);
    final idx = all.indexWhere((f) => f.family == safe);
    return all[(idx + 1) % all.length].family;
  }

  static String shortLabel(String family) {
    switch (sanitize(family)) {
      case patrickHand:
        return 'Patrick';
      case jetBrainsMono:
        return 'Mono';
      default:
        return 'Inter';
    }
  }
}

/// Single source of truth for a page's logical coordinate grid so templates,
/// ink strokes, vector shapes, and converted `TextBoxItem`s always share the
/// exact same coordinate space across zoom/pan levels.
class PageCoordinateSpace {
  const PageCoordinateSpace({
    required this.pageWidth,
    required this.pageHeight,
    required this.lineHeight,
    required this.firstLineY,
    required this.isLined,
  });

  final double pageWidth;
  final double pageHeight;
  final double lineHeight;
  final double firstLineY;
  final bool isLined;
}

/// First-class, persistent, font-rendered editable text block created by
/// offline handwriting-to-text (Zoom Writing Window or Select-to-Text)
/// or manual typing. Stored in `PageModel.textBoxes` (never flattened as ink).
class TextBoxItem {
  const TextBoxItem({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.fontSize = 18.0,
    this.fontFamily = BundledConversionFonts.inter,
    this.color = 0xFF141721,
    this.alternates = const [],
    this.isLineAligned = true,
    this.lineIndex,
  });

  final String id;
  final String text;
  final double x;
  final double y;
  final double fontSize;
  final String fontFamily;
  final int color;
  final List<String> alternates;
  final bool isLineAligned;
  final int? lineIndex;

  Color get textColor => Color(color);

  TextBoxItem copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    double? fontSize,
    String? fontFamily,
    int? color,
    List<String>? alternates,
    bool? isLineAligned,
    int? lineIndex,
    bool clearLineIndex = false,
  }) {
    return TextBoxItem(
      id: id ?? this.id,
      text: text ?? this.text,
      x: x ?? this.x,
      y: y ?? this.y,
      fontSize: fontSize ?? this.fontSize,
      fontFamily: fontFamily != null
          ? BundledConversionFonts.sanitize(fontFamily)
          : BundledConversionFonts.sanitize(this.fontFamily),
      color: color ?? this.color,
      alternates: alternates ?? this.alternates,
      isLineAligned: isLineAligned ?? this.isLineAligned,
      lineIndex: clearLineIndex ? null : (lineIndex ?? this.lineIndex),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'x': x,
        'y': y,
        'fontSize': fontSize,
        'fontFamily': fontFamily,
        'color': color,
        'alternates': alternates,
        'isLineAligned': isLineAligned,
        if (lineIndex != null) 'lineIndex': lineIndex,
      };

  factory TextBoxItem.fromJson(Map<String, dynamic> json) => TextBoxItem(
        id: json['id'] as String? ?? '',
        text: json['text'] as String? ?? '',
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 18.0,
        fontFamily: BundledConversionFonts.sanitize(
          json['fontFamily'] as String?,
        ),
        color: json['color'] as int? ?? 0xFF141721,
        alternates: (json['alternates'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        isLineAligned: json['isLineAligned'] as bool? ?? true,
        lineIndex: (json['lineIndex'] as num?)?.toInt(),
      );
}

class PageModel {
  /// Computes template-derived `(lineHeight, firstLineY)` for automatic
  /// backward-compatible migration of older saved notes.
  static ({double lineHeight, double firstLineY}) inferLineMetrics(
    PaperType paperType, {
    double pageWidth = 794,
    double pageHeight = 1123,
  }) {
    final minDim = pageWidth < pageHeight ? pageWidth : pageHeight;
    final u = (minDim / 794.0).clamp(0.18, 1.45).toDouble();
    final mt = pageHeight * 0.028;
    switch (paperType) {
      case PaperType.ruled:
        final step = (32.0 * u).clamp(8.0, 42.0).toDouble();
        return (lineHeight: step, firstLineY: mt + step * 0.5);
      case PaperType.wideRuled:
        final step = (40.0 * u).clamp(10.0, 52.0).toDouble();
        return (lineHeight: step, firstLineY: mt + step * 0.5);
      case PaperType.collegeRuled:
        final step = (26.0 * u).clamp(7.0, 34.0).toDouble();
        return (lineHeight: step, firstLineY: mt + step * 0.5);
      case PaperType.graph:
        final step = (24.0 * u).clamp(6.0, 34.0).toDouble();
        return (lineHeight: step, firstLineY: step);
      case PaperType.cornell:
        final step = (28.0 * u).clamp(8.0, 36.0).toDouble();
        final headerH = (pageHeight * 0.046).clamp(14.0, 56.0).toDouble();
        final gap = (pageHeight * 0.014).clamp(4.0, 18.0).toDouble();
        final contentTop = mt + headerH + gap;
        final contentH = pageHeight - contentTop - pageHeight * 0.032;
        final headerLineY = contentTop + contentH * 0.06;
        final labelSize = (10.5 * u).clamp(4.5, 13.0).toDouble();
        return (lineHeight: step, firstLineY: headerLineY + labelSize * 2.6);
      default:
        // Sensible default for blank/dotGrid/custom pages.
        return const (lineHeight: 32.0, firstLineY: 64.0);
    }
  }

  PageModel({
    required this.id,
    required this.notebookId,
    required this.ownerUid,
    required this.pageIndex,
    required this.updatedAt,
    this.paperType = PaperType.ruled,
    this.paperColorValue = 0xFFFCFBF7,
    this.templateId,
    this.customBackgroundPath,
    this.pdfPageIndex,
    this.rotationDegrees = 0,
    this.width = 794,
    this.height = 1123,
    this.strokes = const [],
    this.elements = const [],
    this.shapes = const [],
    this.textBoxes = const [],
    double? lineHeight,
    double? firstLineY,
    this.recognizedText = '',
    this.isBookmarked = false,
    this.version = 1,
    this.checksum = '',
  })  : lineHeight = (lineHeight != null && lineHeight > 0)
            ? lineHeight
            : inferLineMetrics(paperType, pageWidth: width, pageHeight: height)
                .lineHeight,
        firstLineY = (firstLineY != null && firstLineY > 0)
            ? firstLineY
            : inferLineMetrics(paperType, pageWidth: width, pageHeight: height)
                .firstLineY;

  final String id;
  final String notebookId;
  final String ownerUid;
  final int pageIndex;
  final PaperType paperType;
  final int paperColorValue;
  final String? templateId;
  final String? customBackgroundPath;
  final int? pdfPageIndex;
  final int rotationDegrees;
  final double width;
  final double height;
  final List<StrokeModel> strokes;
  final List<PageElementModel> elements;
  final List<VectorShapeModel> shapes;
  final List<TextBoxItem> textBoxes;
  final double lineHeight;
  final double firstLineY;
  final String recognizedText;
  final bool isBookmarked;
  final DateTime updatedAt;
  final int version;
  final String checksum;

  bool get isLinedPaper =>
      paperType == PaperType.ruled ||
      paperType == PaperType.wideRuled ||
      paperType == PaperType.collegeRuled ||
      paperType == PaperType.graph ||
      paperType == PaperType.cornell;

  PageCoordinateSpace get coordinateSpace => PageCoordinateSpace(
        pageWidth: width,
        pageHeight: height,
        lineHeight: lineHeight,
        firstLineY: firstLineY,
        isLined: isLinedPaper,
      );

  String computeContentChecksum() {
    return computeSha256(jsonEncode({
      'id': id,
      'pageIndex': pageIndex,
      'paperType': paperType.name,
      'paperColorValue': paperColorValue,
      'templateId': templateId,
      'rotationDegrees': rotationDegrees,
      'strokes': strokes.map((s) => s.toJson()).toList(),
      'elements': elements.map((e) => e.toJson()).toList(),
      'shapes': shapes.map((s) => s.toJson()).toList(),
      'textBoxes': textBoxes.map((t) => t.toJson()).toList(),
      'lineHeight': lineHeight,
      'firstLineY': firstLineY,
      'recognizedText': recognizedText,
      'isBookmarked': isBookmarked,
    }));
  }

  PageModel copyWith({
    int? pageIndex,
    String? ownerUid,
    PaperType? paperType,
    int? paperColorValue,
    String? templateId,
    String? customBackgroundPath,
    int? pdfPageIndex,
    int? rotationDegrees,
    double? width,
    double? height,
    List<StrokeModel>? strokes,
    List<PageElementModel>? elements,
    List<VectorShapeModel>? shapes,
    List<TextBoxItem>? textBoxes,
    double? lineHeight,
    double? firstLineY,
    String? recognizedText,
    bool? isBookmarked,
    DateTime? updatedAt,
    int? version,
    String? checksum,
  }) {
    final nextPaperType = paperType ?? this.paperType;
    final nextW = width ?? this.width;
    final nextH = height ?? this.height;
    final paperChanged =
        paperType != null && paperType != this.paperType;
    return PageModel(
      id: id,
      notebookId: notebookId,
      ownerUid: ownerUid ?? this.ownerUid,
      pageIndex: pageIndex ?? this.pageIndex,
      paperType: nextPaperType,
      paperColorValue: paperColorValue ?? this.paperColorValue,
      templateId: templateId ?? this.templateId,
      customBackgroundPath: customBackgroundPath ?? this.customBackgroundPath,
      pdfPageIndex: pdfPageIndex ?? this.pdfPageIndex,
      rotationDegrees: rotationDegrees ?? this.rotationDegrees,
      width: nextW,
      height: nextH,
      strokes: strokes ?? this.strokes,
      elements: elements ?? this.elements,
      shapes: shapes ?? this.shapes,
      textBoxes: textBoxes ?? this.textBoxes,
      lineHeight: lineHeight ?? (paperChanged ? null : this.lineHeight),
      firstLineY: firstLineY ?? (paperChanged ? null : this.firstLineY),
      recognizedText: recognizedText ?? this.recognizedText,
      isBookmarked: isBookmarked ?? this.isBookmarked,
      updatedAt: updatedAt ?? this.updatedAt,
      version: version ?? this.version,
      checksum: checksum ?? this.checksum,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'notebook_id': notebookId,
        'owner_uid': ownerUid,
        'page_index': pageIndex,
        'paper_type': paperType.name,
        'paper_color': paperColorValue,
        'template_id': templateId,
        'custom_background_path': customBackgroundPath,
        'pdf_page_index': pdfPageIndex,
        'rotation_degrees': rotationDegrees,
        'width': width,
        'height': height,
        'strokes_json': jsonEncode(strokes.map((s) => s.toJson()).toList()),
        'elements_json': jsonEncode(elements.map((e) => e.toJson()).toList()),
        'shapes_json': jsonEncode(shapes.map((s) => s.toJson()).toList()),
        'text_boxes_json': jsonEncode(textBoxes.map((t) => t.toJson()).toList()),
        'line_height': lineHeight,
        'first_line_y': firstLineY,
        'recognized_text': recognizedText,
        'is_bookmarked': isBookmarked ? 1 : 0,
        'updated_at': updatedAt.toIso8601String(),
        'version': version,
        'checksum': checksum.isEmpty ? computeContentChecksum() : checksum,
      };

  factory PageModel.fromDbMap(Map<String, dynamic> m) {
    final strokesRaw =
        jsonDecode(m['strokes_json'] as String? ?? '[]') as List<dynamic>;
    final elementsRaw =
        jsonDecode(m['elements_json'] as String? ?? '[]') as List<dynamic>;
    final shapesRaw =
        jsonDecode(m['shapes_json'] as String? ?? '[]') as List<dynamic>;
    final List<dynamic> textBoxesRaw;
    if (m['text_boxes_json'] is String) {
      textBoxesRaw = jsonDecode(m['text_boxes_json'] as String) as List<dynamic>;
    } else if (m['textBoxes'] is List) {
      textBoxesRaw = m['textBoxes'] as List<dynamic>;
    } else {
      textBoxesRaw = const [];
    }
    final paperType = PaperType.fromName(m['paper_type'] as String?);
    final w = (m['width'] as num?)?.toDouble() ?? 794;
    final h = (m['height'] as num?)?.toDouble() ?? 1123;
    final rawLineHeight =
        (m['line_height'] as num? ?? m['lineHeight'] as num?)?.toDouble();
    final rawFirstLineY =
        (m['first_line_y'] as num? ?? m['firstLineY'] as num?)?.toDouble();
    final inferred = inferLineMetrics(paperType, pageWidth: w, pageHeight: h);

    return PageModel(
      id: m['id'] as String,
      notebookId: m['notebook_id'] as String,
      ownerUid: m['owner_uid'] as String? ?? 'local',
      pageIndex: m['page_index'] as int? ?? 0,
      paperType: paperType,
      paperColorValue: m['paper_color'] as int? ?? 0xFFFCFBF7,
      templateId: m['template_id'] as String?,
      customBackgroundPath: m['custom_background_path'] as String?,
      pdfPageIndex: m['pdf_page_index'] as int?,
      rotationDegrees: m['rotation_degrees'] as int? ?? 0,
      width: w,
      height: h,
      strokes: strokesRaw
          .map((e) => StrokeModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      elements: elementsRaw
          .map((e) =>
              PageElementModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      shapes: shapesRaw
          .map((e) =>
              VectorShapeModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      textBoxes: textBoxesRaw
          .map((e) => TextBoxItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      lineHeight: (rawLineHeight != null && rawLineHeight > 0)
          ? rawLineHeight
          : inferred.lineHeight,
      firstLineY: (rawFirstLineY != null && rawFirstLineY > 0)
          ? rawFirstLineY
          : inferred.firstLineY,
      recognizedText: m['recognized_text'] as String? ?? '',
      isBookmarked: (m['is_bookmarked'] as int? ?? 0) == 1,
      updatedAt: DateTime.parse(m['updated_at'] as String),
      version: m['version'] as int? ?? 1,
      checksum: m['checksum'] as String? ?? '',
    );
  }
}

enum TemplateCategory {
  planning('Planning'),
  productivity('Productivity'),
  academic('Academic'),
  creative('Creative'),
  personal('Personal'),
  custom('My Templates');

  const TemplateCategory(this.label);
  final String label;

  static TemplateCategory fromName(String? name) =>
      TemplateCategory.values.firstWhere(
        (e) => e.name == name,
        orElse: () => TemplateCategory.planning,
      );
}

class TemplateModel {
  const TemplateModel({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    this.paperType = PaperType.ruled,
    this.paperColorValue = 0xFFFCFBF7,
    this.accentColorValue = 0xFF4E68F5,
    this.orientation = PageOrientation.portrait,
    this.isCustom = false,
    this.customPdfPath,
    this.ownerUid = 'builtin',
    this.sections = const [],
  });

  final String id;
  final String name;
  final TemplateCategory category;
  final String description;
  final PaperType paperType;
  final int paperColorValue;
  final int accentColorValue;
  final PageOrientation orientation;
  final bool isCustom;
  final String? customPdfPath;
  final String ownerUid;
  final List<String> sections;

  TemplateModel copyWith({
    String? id,
    String? name,
    TemplateCategory? category,
    String? description,
    PaperType? paperType,
    int? paperColorValue,
    int? accentColorValue,
    PageOrientation? orientation,
    bool? isCustom,
    String? customPdfPath,
    String? ownerUid,
    List<String>? sections,
  }) {
    return TemplateModel(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      description: description ?? this.description,
      paperType: paperType ?? this.paperType,
      paperColorValue: paperColorValue ?? this.paperColorValue,
      accentColorValue: accentColorValue ?? this.accentColorValue,
      orientation: orientation ?? this.orientation,
      isCustom: isCustom ?? this.isCustom,
      customPdfPath: customPdfPath ?? this.customPdfPath,
      ownerUid: ownerUid ?? this.ownerUid,
      sections: sections ?? this.sections,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'name': name,
        'category': category.name,
        'description': description,
        'paper_type': paperType.name,
        'paper_color': paperColorValue,
        'accent_color': accentColorValue,
        'orientation': orientation.name,
        'is_custom': isCustom ? 1 : 0,
        'custom_pdf_path': customPdfPath,
        'owner_uid': ownerUid,
        'sections_json': jsonEncode(sections),
      };

  factory TemplateModel.fromDbMap(Map<String, dynamic> m) => TemplateModel(
        id: m['id'] as String,
        name: m['name'] as String,
        category: TemplateCategory.fromName(m['category'] as String?),
        description: m['description'] as String? ?? '',
        paperType: PaperType.fromName(m['paper_type'] as String?),
        paperColorValue: m['paper_color'] as int? ?? 0xFFFCFBF7,
        accentColorValue: m['accent_color'] as int? ?? 0xFF4E68F5,
        orientation: PageOrientation.fromName(m['orientation'] as String?),
        isCustom: (m['is_custom'] as int? ?? 0) == 1,
        customPdfPath: m['custom_pdf_path'] as String?,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        sections:
            (jsonDecode(m['sections_json'] as String? ?? '[]') as List<dynamic>)
                .map((e) => e.toString())
                .toList(),
      );
}

enum PlannerKind {
  weeklyMinimal('Minimal Weekly'),
  weeklyDetailed('Detailed Weekly'),
  weeklyAcademic('Academic Weekly'),
  daily('Daily Planner'),
  monthly('Monthly Planner'),
  yearly('Yearly Planner');

  const PlannerKind(this.label);
  final String label;

  static PlannerKind fromName(String? name) => PlannerKind.values.firstWhere(
        (e) => e.name == name,
        orElse: () => PlannerKind.weeklyMinimal,
      );
}

class PlannerEntryModel {
  const PlannerEntryModel({
    required this.id,
    required this.ownerUid,
    required this.kind,
    required this.dateKey,
    required this.title,
    required this.data,
    required this.strokes,
    required this.updatedAt,
    this.version = 1,
    this.syncStatus = SyncStatus.pending,
    this.checksum = '',
  });

  final String id;
  final String ownerUid;
  final PlannerKind kind;
  final String dateKey;
  final String title;
  final Map<String, dynamic> data;
  final List<StrokeModel> strokes;
  final DateTime updatedAt;
  final int version;
  final SyncStatus syncStatus;
  final String checksum;

  String computeContentChecksum() => computeSha256(jsonEncode({
        'id': id,
        'kind': kind.name,
        'dateKey': dateKey,
        'title': title,
        'data': data,
        'strokes': strokes.map((s) => s.toJson()).toList(),
      }));

  PlannerEntryModel copyWith({
    String? ownerUid,
    PlannerKind? kind,
    String? dateKey,
    String? title,
    Map<String, dynamic>? data,
    List<StrokeModel>? strokes,
    DateTime? updatedAt,
    int? version,
    SyncStatus? syncStatus,
    String? checksum,
  }) =>
      PlannerEntryModel(
        id: id,
        ownerUid: ownerUid ?? this.ownerUid,
        kind: kind ?? this.kind,
        dateKey: dateKey ?? this.dateKey,
        title: title ?? this.title,
        data: data ?? this.data,
        strokes: strokes ?? this.strokes,
        updatedAt: updatedAt ?? this.updatedAt,
        version: version ?? this.version,
        syncStatus: syncStatus ?? this.syncStatus,
        checksum: checksum ?? this.checksum,
      );

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'owner_uid': ownerUid,
        'kind': kind.name,
        'date_key': dateKey,
        'title': title,
        'data_json': jsonEncode(data),
        'strokes_json': jsonEncode(strokes.map((s) => s.toJson()).toList()),
        'updated_at': updatedAt.toIso8601String(),
        'version': version,
        'sync_status': syncStatus.name,
        'checksum': checksum.isEmpty ? computeContentChecksum() : checksum,
      };

  factory PlannerEntryModel.fromDbMap(Map<String, dynamic> m) =>
      PlannerEntryModel(
        id: m['id'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        kind: PlannerKind.fromName(m['kind'] as String?),
        dateKey: m['date_key'] as String,
        title: m['title'] as String? ?? 'Planner',
        data: Map<String, dynamic>.from(
            jsonDecode(m['data_json'] as String? ?? '{}') as Map),
        strokes: (jsonDecode(m['strokes_json'] as String? ?? '[]')
                as List<dynamic>)
            .map((e) =>
                StrokeModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        updatedAt: DateTime.parse(m['updated_at'] as String),
        version: m['version'] as int? ?? 1,
        syncStatus: SyncStatus.fromName(m['sync_status'] as String?),
        checksum: m['checksum'] as String? ?? '',
      );
}

class WhiteboardModel {
  const WhiteboardModel({
    required this.id,
    required this.title,
    required this.ownerUid,
    required this.createdAt,
    required this.updatedAt,
    this.backgroundType = PaperType.dotGrid,
    this.backgroundColorValue = 0xFFFBFBFD,
    this.strokes = const [],
    this.elements = const [],
    this.isFavorite = false,
    this.tags = const [],
    this.version = 1,
    this.deletedAt,
    this.syncStatus = SyncStatus.pending,
    this.checksum = '',
  });

  final String id;
  final String title;
  final String ownerUid;
  final PaperType backgroundType;
  final int backgroundColorValue;
  final List<StrokeModel> strokes;
  final List<PageElementModel> elements;
  final bool isFavorite;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int version;
  final DateTime? deletedAt;
  final SyncStatus syncStatus;
  final String checksum;

  String computeContentChecksum() => computeSha256(jsonEncode({
        'id': id,
        'title': title,
        'backgroundType': backgroundType.name,
        'strokes': strokes.map((s) => s.toJson()).toList(),
        'elements': elements.map((e) => e.toJson()).toList(),
      }));

  WhiteboardModel copyWith({
    String? title,
    String? ownerUid,
    PaperType? backgroundType,
    int? backgroundColorValue,
    List<StrokeModel>? strokes,
    List<PageElementModel>? elements,
    bool? isFavorite,
    List<String>? tags,
    DateTime? updatedAt,
    int? version,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    SyncStatus? syncStatus,
    String? checksum,
  }) =>
      WhiteboardModel(
        id: id,
        title: title ?? this.title,
        ownerUid: ownerUid ?? this.ownerUid,
        backgroundType: backgroundType ?? this.backgroundType,
        backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
        strokes: strokes ?? this.strokes,
        elements: elements ?? this.elements,
        isFavorite: isFavorite ?? this.isFavorite,
        tags: tags ?? this.tags,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        version: version ?? this.version,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        syncStatus: syncStatus ?? this.syncStatus,
        checksum: checksum ?? this.checksum,
      );

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'title': title,
        'owner_uid': ownerUid,
        'background_type': backgroundType.name,
        'background_color': backgroundColorValue,
        'strokes_json': jsonEncode(strokes.map((s) => s.toJson()).toList()),
        'elements_json': jsonEncode(elements.map((e) => e.toJson()).toList()),
        'is_favorite': isFavorite ? 1 : 0,
        'tags_json': jsonEncode(tags),
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'version': version,
        'deleted_at': deletedAt?.toIso8601String(),
        'sync_status': syncStatus.name,
        'checksum': checksum.isEmpty ? computeContentChecksum() : checksum,
      };

  factory WhiteboardModel.fromDbMap(Map<String, dynamic> m) => WhiteboardModel(
        id: m['id'] as String,
        title: m['title'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        backgroundType: PaperType.fromName(m['background_type'] as String?),
        backgroundColorValue: m['background_color'] as int? ?? 0xFFFBFBFD,
        strokes: (jsonDecode(m['strokes_json'] as String? ?? '[]')
                as List<dynamic>)
            .map((e) =>
                StrokeModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        elements: (jsonDecode(m['elements_json'] as String? ?? '[]')
                as List<dynamic>)
            .map((e) =>
                PageElementModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        isFavorite: (m['is_favorite'] as int? ?? 0) == 1,
        tags: (jsonDecode(m['tags_json'] as String? ?? '[]') as List<dynamic>)
            .map((e) => e.toString())
            .toList(),
        createdAt: DateTime.parse(m['created_at'] as String),
        updatedAt: DateTime.parse(m['updated_at'] as String),
        version: m['version'] as int? ?? 1,
        deletedAt: m['deleted_at'] != null
            ? DateTime.parse(m['deleted_at'] as String)
            : null,
        syncStatus: SyncStatus.fromName(m['sync_status'] as String?),
        checksum: m['checksum'] as String? ?? '',
      );
}

class AudioTimestampMarker {
  const AudioTimestampMarker({
    required this.positionMs,
    required this.label,
    this.strokeId,
  });

  final int positionMs;
  final String label;
  final String? strokeId;

  Map<String, dynamic> toJson() => {
        'positionMs': positionMs,
        'label': label,
        'strokeId': strokeId,
      };

  factory AudioTimestampMarker.fromJson(Map<String, dynamic> json) =>
      AudioTimestampMarker(
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        label: json['label'] as String? ?? '',
        strokeId: json['strokeId'] as String?,
      );
}

class AudioRecordingModel {
  const AudioRecordingModel({
    required this.id,
    required this.notebookId,
    required this.pageId,
    required this.ownerUid,
    required this.title,
    required this.filePath,
    required this.durationMs,
    required this.createdAt,
    this.markers = const [],
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String notebookId;
  final String pageId;
  final String ownerUid;
  final String title;
  final String filePath;
  final int durationMs;
  final DateTime createdAt;
  final List<AudioTimestampMarker> markers;
  final SyncStatus syncStatus;

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'notebook_id': notebookId,
        'page_id': pageId,
        'owner_uid': ownerUid,
        'title': title,
        'file_path': filePath,
        'duration_ms': durationMs,
        'created_at': createdAt.toIso8601String(),
        'markers_json': jsonEncode(markers.map((e) => e.toJson()).toList()),
        'sync_status': syncStatus.name,
      };

  factory AudioRecordingModel.fromDbMap(Map<String, dynamic> m) =>
      AudioRecordingModel(
        id: m['id'] as String,
        notebookId: m['notebook_id'] as String,
        pageId: m['page_id'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        title: m['title'] as String? ?? 'Audio Note',
        filePath: m['file_path'] as String,
        durationMs: m['duration_ms'] as int? ?? 0,
        createdAt: DateTime.parse(m['created_at'] as String),
        markers: (jsonDecode(m['markers_json'] as String? ?? '[]')
                as List<dynamic>)
            .map((e) => AudioTimestampMarker.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        syncStatus: SyncStatus.fromName(m['sync_status'] as String?),
      );
}

class SyncConflictModel {
  const SyncConflictModel({
    required this.id,
    required this.ownerUid,
    required this.entityType,
    required this.entityId,
    required this.title,
    required this.localJson,
    required this.remoteJson,
    required this.localUpdatedAt,
    required this.remoteUpdatedAt,
    required this.detectedAt,
  });

  final String id;
  final String ownerUid;
  final String entityType;
  final String entityId;
  final String title;
  final String localJson;
  final String remoteJson;
  final DateTime localUpdatedAt;
  final DateTime remoteUpdatedAt;
  final DateTime detectedAt;

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'owner_uid': ownerUid,
        'entity_type': entityType,
        'entity_id': entityId,
        'title': title,
        'local_json': localJson,
        'remote_json': remoteJson,
        'local_updated_at': localUpdatedAt.toIso8601String(),
        'remote_updated_at': remoteUpdatedAt.toIso8601String(),
        'detected_at': detectedAt.toIso8601String(),
      };

  factory SyncConflictModel.fromDbMap(Map<String, dynamic> m) =>
      SyncConflictModel(
        id: m['id'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        entityType: m['entity_type'] as String,
        entityId: m['entity_id'] as String,
        title: m['title'] as String? ?? 'Untitled',
        localJson: m['local_json'] as String,
        remoteJson: m['remote_json'] as String,
        localUpdatedAt: DateTime.parse(m['local_updated_at'] as String),
        remoteUpdatedAt: DateTime.parse(m['remote_updated_at'] as String),
        detectedAt: DateTime.parse(m['detected_at'] as String),
      );
}

class BackupRecordModel {
  const BackupRecordModel({
    required this.id,
    required this.ownerUid,
    required this.filePath,
    required this.createdAt,
    required this.sizeBytes,
    required this.notebookCount,
    required this.sha256Checksum,
    this.cloudPath,
    this.isVerified = true,
  });

  final String id;
  final String ownerUid;
  final String filePath;
  final String? cloudPath;
  final DateTime createdAt;
  final int sizeBytes;
  final int notebookCount;
  final String sha256Checksum;
  final bool isVerified;

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'owner_uid': ownerUid,
        'file_path': filePath,
        'cloud_path': cloudPath,
        'created_at': createdAt.toIso8601String(),
        'size_bytes': sizeBytes,
        'notebook_count': notebookCount,
        'sha256_checksum': sha256Checksum,
        'is_verified': isVerified ? 1 : 0,
      };

  factory BackupRecordModel.fromDbMap(Map<String, dynamic> m) =>
      BackupRecordModel(
        id: m['id'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        filePath: m['file_path'] as String,
        cloudPath: m['cloud_path'] as String?,
        createdAt: DateTime.parse(m['created_at'] as String),
        sizeBytes: m['size_bytes'] as int? ?? 0,
        notebookCount: m['notebook_count'] as int? ?? 0,
        sha256Checksum: m['sha256_checksum'] as String? ?? '',
        isVerified: (m['is_verified'] as int? ?? 1) == 1,
      );
}

class NotebookVersionSnapshot {
  const NotebookVersionSnapshot({
    required this.id,
    required this.notebookId,
    required this.ownerUid,
    required this.version,
    required this.snapshotJson,
    required this.createdAt,
    required this.reason,
  });

  final String id;
  final String notebookId;
  final String ownerUid;
  final int version;
  final String snapshotJson;
  final DateTime createdAt;
  final String reason;

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'notebook_id': notebookId,
        'owner_uid': ownerUid,
        'version': version,
        'snapshot_json': snapshotJson,
        'created_at': createdAt.toIso8601String(),
        'reason': reason,
      };

  factory NotebookVersionSnapshot.fromDbMap(Map<String, dynamic> m) =>
      NotebookVersionSnapshot(
        id: m['id'] as String,
        notebookId: m['notebook_id'] as String,
        ownerUid: m['owner_uid'] as String? ?? 'local',
        version: m['version'] as int? ?? 1,
        snapshotJson: m['snapshot_json'] as String,
        createdAt: DateTime.parse(m['created_at'] as String),
        reason: m['reason'] as String? ?? 'Autosave',
      );
}
