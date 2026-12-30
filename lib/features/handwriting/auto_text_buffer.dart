import 'dart:async';
import '../../core/models/models.dart';

/// Debounced word-stroke buffer for Live "Auto-Text" handwriting mode.
///
/// Safeguards:
/// 1. Collects completed strokes belonging to the current writing group inside
///    `_pendingWordStrokes`.
/// 2. Cancels/resets the debounce timer on every `onPointerDown` /
///    `onPointerMove` so active strokes are never interrupted.
/// 3. Snapshots and clears `_pendingWordStrokes` *before* calling [onWordReady]
///    so concurrent writing immediately enters a fresh buffer.
/// 4. Assigns a monotonically increasing `generationId` to every dispatched
///    batch and exposes [invalidate] / [isGenerationValid] so stale async
///    recognition results can never overwrite newer writing or post-Undo state.
/// 5. Skips unchanged stroke signatures so identical handwriting is never
///    re-recognized redundantly.
class AutoTextWordBuffer {
  AutoTextWordBuffer({
    this.debounceDuration = const Duration(milliseconds: 850),
    required this.onWordReady,
  });

  final Duration debounceDuration;
  final void Function(List<StrokeModel> wordStrokes, int generationId)
      onWordReady;

  final List<StrokeModel> _pendingWordStrokes = [];
  Timer? _debounceTimer;
  bool _pointerActive = false;
  int _generation = 0;
  int _invalidatedBeforeGeneration = 0;
  String? _lastDispatchedSignature;

  List<StrokeModel> get pendingStrokes => List.unmodifiable(_pendingWordStrokes);
  bool get hasPendingStrokes => _pendingWordStrokes.isNotEmpty;
  int get currentGeneration => _generation;

  /// Returns true if an async recognition result for [generationId] is still
  /// allowed to commit (i.e. has not been invalidated by page switch, undo,
  /// erase, or turning Auto-Text off).
  bool isGenerationValid(int generationId) =>
      generationId > _invalidatedBeforeGeneration;

  /// Invalidates all previously dispatched in-flight recognition requests
  /// (call on page switch, Undo/Redo, eraser action, or turning Auto-Text OFF).
  void invalidateInFlight() {
    _generation++;
    _invalidatedBeforeGeneration = _generation;
    _lastDispatchedSignature = null;
  }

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
  /// the inactivity timer.
  void addStrokeAndStartTimer(StrokeModel stroke) {
    _pointerActive = false;
    if (stroke.points.isEmpty) return;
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

    final sig = _computeSignature(snapshot);
    if (sig == _lastDispatchedSignature) return;
    _lastDispatchedSignature = sig;

    _generation++;
    final genId = _generation;
    onWordReady(snapshot, genId);
  }

  void clear() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pointerActive = false;
    _pendingWordStrokes.clear();
    invalidateInFlight();
  }

  void dispose() => clear();

  static String _computeSignature(List<StrokeModel> strokes) {
    return strokes
        .map((s) => '${s.id}:${s.points.length}:${s.bounds.left.round()}')
        .join('|');
  }
}
