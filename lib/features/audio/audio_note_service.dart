import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';

/// Audio note-taking service attached to notebook pages with explicit
/// microphone consent, pause/resume, timestamp markers, and audio export.
class AudioNoteController extends ChangeNotifier {
  AudioNoteController({required this.db});

  static const _uuid = Uuid();
  final AppDatabase db;
  AudioRecorder? _recorderInstance;
  AudioPlayer? _playerInstance;
  AudioRecorder get _recorder => _recorderInstance ??= AudioRecorder();
  AudioPlayer get _player => _playerInstance ??= AudioPlayer();

  bool isRecording = false;
  bool isPaused = false;
  bool isPlaying = false;
  String? playingRecordingId;
  Duration recordDuration = Duration.zero;
  Duration playbackPosition = Duration.zero;
  Duration playbackTotal = Duration.zero;
  Timer? _recordTimer;
  String? _activeRecordingPath;
  final List<AudioTimestampMarker> _activeMarkers = [];

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;

  void initPlaybackListeners() {
    _posSub?.cancel();
    _durSub?.cancel();
    _completeSub?.cancel();
    _posSub = _player.onPositionChanged.listen((d) {
      playbackPosition = d;
      notifyListeners();
    });
    _durSub = _player.onDurationChanged.listen((d) {
      playbackTotal = d;
      notifyListeners();
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      isPlaying = false;
      playingRecordingId = null;
      playbackPosition = Duration.zero;
      notifyListeners();
    });
  }

  /// Requests Android microphone permission explicitly ONLY on user tap.
  Future<bool> startRecording({
    required String notebookId,
    required String pageId,
  }) async {
    final perm = await Permission.microphone.request();
    if (!perm.isGranted) {
      return false;
    }
    final hasPerm = await _recorder.hasPermission();
    if (!hasPerm) return false;

    final dir = await getApplicationDocumentsDirectory();
    final audioDir = Directory(p.join(dir.path, 'audio_notes'));
    if (!audioDir.existsSync()) {
      await audioDir.create(recursive: true);
    }
    final filePath = p.join(audioDir.path, 'note_${_uuid.v4()}.m4a');
    _activeRecordingPath = filePath;
    _activeMarkers.clear();
    recordDuration = Duration.zero;

    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000),
      path: filePath,
    );
    isRecording = true;
    isPaused = false;
    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (isRecording && !isPaused) {
        recordDuration += const Duration(seconds: 1);
        notifyListeners();
      }
    });
    notifyListeners();
    return true;
  }

  Future<void> pauseOrResumeRecording() async {
    if (!isRecording) return;
    if (isPaused) {
      await _recorder.resume();
      isPaused = false;
    } else {
      await _recorder.pause();
      isPaused = true;
    }
    notifyListeners();
  }

  /// Links a note/stroke timestamp marker to the current recording elapsed time.
  void addTimestampMarker(String label, {String? strokeId}) {
    if (!isRecording) return;
    _activeMarkers.add(AudioTimestampMarker(
      positionMs: recordDuration.inMilliseconds,
      label: label,
      strokeId: strokeId,
    ));
    notifyListeners();
  }

  Future<AudioRecordingModel?> stopAndSaveRecording({
    required String notebookId,
    required String pageId,
    required String ownerUid,
    String? title,
  }) async {
    if (!isRecording) return null;
    _recordTimer?.cancel();
    final path = await _recorder.stop() ?? _activeRecordingPath;
    isRecording = false;
    isPaused = false;
    notifyListeners();
    if (path == null) return null;

    final rec = AudioRecordingModel(
      id: _uuid.v4(),
      notebookId: notebookId,
      pageId: pageId,
      ownerUid: ownerUid,
      title: title ?? 'Audio Note (${_formatDuration(recordDuration)})',
      filePath: path,
      durationMs: recordDuration.inMilliseconds,
      createdAt: DateTime.now(),
      markers: List<AudioTimestampMarker>.from(_activeMarkers),
    );
    await db.upsertAudioRecording(rec);
    return rec;
  }

  Future<void> playRecording(AudioRecordingModel rec, {Duration? seekTo}) async {
    initPlaybackListeners();
    if (playingRecordingId == rec.id && isPlaying && seekTo == null) {
      await _player.pause();
      isPlaying = false;
      notifyListeners();
      return;
    }
    await _player.play(DeviceFileSource(rec.filePath));
    if (seekTo != null) {
      await _player.seek(seekTo);
    }
    playingRecordingId = rec.id;
    isPlaying = true;
    notifyListeners();
  }

  Future<void> stopPlayback() async {
    await _player.stop();
    isPlaying = false;
    playingRecordingId = null;
    playbackPosition = Duration.zero;
    notifyListeners();
  }

  Future<void> exportRecording(AudioRecordingModel rec) async {
    if (!File(rec.filePath).existsSync()) return;
    await Share.shareXFiles([XFile(rec.filePath)], text: rec.title);
  }

  static String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _completeSub?.cancel();
    _recorderInstance?.dispose();
    _playerInstance?.dispose();
    super.dispose();
  }
}
