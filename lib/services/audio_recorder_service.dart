import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class AudioRecorderService {
  AudioRecorder? _recorder;
  String? _currentPath;
  bool _isRecording = false;

  AudioRecorder get _instance => _recorder ??= AudioRecorder();

  bool get isRecording => _isRecording;

  Future<bool> hasPermission() async {
    return _instance.hasPermission();
  }

  Stream<double> get amplitudeStream {
    return _instance
        .onAmplitudeChanged(const Duration(milliseconds: 80))
        .map((amp) {
      // Normalize dBFS (-50..0) to 0.0..1.0
      final normalized = (amp.current + 50.0) / 50.0;
      return normalized.clamp(0.05, 1.0);
    });
  }

  Future<String?> startRecording() async {
    final permitted = await _instance.hasPermission();
    if (!permitted) return null;

    final docsDir = await getApplicationDocumentsDirectory();
    final voiceDir = Directory(p.join(docsDir.path, 'voice_recordings'));
    if (!await voiceDir.exists()) {
      await voiceDir.create(recursive: true);
    }

    final fileName = 'rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
    final path = p.join(voiceDir.path, fileName);

    const config = RecordConfig(
      encoder: AudioEncoder.aacLc,
      sampleRate: 44100,
      numChannels: 1,
      bitRate: 96000,
    );

    await _instance.start(config, path: path);
    _currentPath = path;
    _isRecording = true;
    return path;
  }

  Future<String?> stopRecording() async {
    if (!_isRecording || _recorder == null) return null;
    final path = await _recorder!.stop();
    _isRecording = false;
    final result = path ?? _currentPath;
    _currentPath = null;
    return result;
  }

  Future<void> cancelRecording() async {
    if (_isRecording && _recorder != null) {
      await _recorder!.cancel();
      _isRecording = false;
    }
    if (_currentPath != null) {
      final f = File(_currentPath!);
      if (await f.exists()) {
        await f.delete();
      }
      _currentPath = null;
    }
  }

  Future<void> dispose() async {
    final rec = _recorder;
    _recorder = null;
    if (rec != null) {
      try {
        await rec.dispose();
      } catch (_) {}
    }
  }
}
