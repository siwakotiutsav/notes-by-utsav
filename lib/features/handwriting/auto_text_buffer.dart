import 'dart:async';
import '../../core/models/models.dart';

/// Debounced word-stroke buffer for Live "Auto-Text" handwriting mode.
///
/// Behavior:
/// 1. Collects every stroke belonging to the current word inside
///    `_pendingWordStrokes`.
/// 2. Cancels/resets the 650ms debounce timer on every `onPointerDown` /
///    `onPointerMove` so recognition never fires mid-stroke.
/// 3. After lifting the S Pen (`addStrokeAndStartTimer`) and pausing for
///    [debounceDuration] (default 650ms), **snapshots and clears**
///    `_pendingWordStrokes` *before* calling [onWordReady] so any new strokes
///    written while recognition runs enter a fresh buffer and are never dropped.
class AutoTextWordBuffer {
  AutoTextWordBuffer({
    this.debounceDuration = const Duration(milliseconds: 650),
    required this.onWordReady,
  });

  final Duration debounceDuration;
  final void Function(List<StrokeModel> wordStrokes) onWordReady;

  final List<StrokeModel> _pendingWordStrokes = [];
  Timer? _debounceTimer;
  bool _pointerActive = false;

  List<StrokeModel> get pendingStrokes => List.unmodifiable(_pendingWordStrokes);
  bool get hasPendingStrokes => _pendingWordStrokes.isNotEmpty;

  /// Call on `onPointerDown` when drawing in Auto-Text mode.
  void onPointerDown() {
    _pointerActive = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  /// Call on `onPointerMove` when drawing in Auto-Text mode.
  void onPointerMove() {
    _pointerActive = true;
    if (_debounceTimer != null) {
      _debounceTimer!.cancel();
      _debounceTimer = null;
    }
  }

  /// Call on `onPointerUp` with the committed stroke to buffer it and start
  /// the 650ms inactivity timer.
  void addStrokeAndStartTimer(StrokeModel stroke) {
    _pointerActive = false;
    _pendingWordStrokes.add(stroke);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, flush);
  }

  /// Snapshots and clears `_pendingWordStrokes` *before* invoking [onWordReady]
  /// so concurrent next-word writing never collides with in-flight recognition.
  void flush() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_pointerActive || _pendingWordStrokes.isEmpty) return;
    final snapshot = List<StrokeModel>.from(_pendingWordStrokes);
    _pendingWordStrokes.clear();
    onWordReady(snapshot);
  }

  void clear() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pointerActive = false;
    _pendingWordStrokes.clear();
  }

  void dispose() => clear();
}
