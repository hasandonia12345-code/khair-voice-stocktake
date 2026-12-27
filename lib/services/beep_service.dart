import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

class BeepService {
  static const MethodChannel _channel =
      MethodChannel('com.khairalsham.stocktake/tones');

  AudioPlayer? _audioPlayer;
  StreamSubscription<void>? _completeSub;
  final StreamController<void> _audioCompleteController =
      StreamController<void>.broadcast();
  bool soundEnabled = true;

  Stream<void> get onAudioComplete => _audioCompleteController.stream;

  AudioPlayer get _player {
    if (_audioPlayer == null) {
      final player = AudioPlayer();
      _completeSub = player.onPlayerComplete.listen((_) {
        if (!_audioCompleteController.isClosed) {
          _audioCompleteController.add(null);
        }
      });
      _audioPlayer = player;
    }
    return _audioPlayer!;
  }

  /// Haptic-only cue for starting voice recording so NO audible beep
  /// ever leaks into the recorded .m4a file.
  Future<void> playRecordingStartHaptic() async {
    await HapticFeedback.mediumImpact();
  }

  Future<void> playNewBarcodeBeep() async {
    await HapticFeedback.mediumImpact();
    if (!soundEnabled) return;
    await _invokeTone('new');
  }

  Future<void> playDuplicateBeep() async {
    await HapticFeedback.heavyImpact();
    if (!soundEnabled) return;
    await _invokeTone('duplicate');
  }

  Future<void> playSaveSuccessBeep() async {
    await HapticFeedback.lightImpact();
    if (!soundEnabled) return;
    await _invokeTone('success');
  }

  Future<void> playErrorBeep() async {
    await HapticFeedback.vibrate();
    if (!soundEnabled) return;
    await _invokeTone('error');
  }

  Future<void> playRecordedAudio(String filePath) async {
    await _player.stop();
    await _player.play(DeviceFileSource(filePath));
  }

  Future<void> stopRecordedAudio() async {
    await _audioPlayer?.stop();
  }

  Future<void> _invokeTone(String type) async {
    try {
      await _channel.invokeMethod('playTone', {'type': type});
    } catch (_) {
      // Fallback safely on non-Android / test environments
      await SystemSound.play(SystemSoundType.click);
    }
  }

  Future<void> dispose() async {
    await _completeSub?.cancel();
    _completeSub = null;
    await _audioPlayer?.dispose();
    _audioPlayer = null;
    await _audioCompleteController.close();
  }
}
