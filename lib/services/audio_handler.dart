import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

class AuraAudioHandler extends BaseAudioHandler with SeekHandler {
  Player? _player;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _posSub;

  VoidCallback? onSkipNext;
  VoidCallback? onSkipPrevious;
  VoidCallback? onStopRequested;

  AuraAudioHandler([Player? initialPlayer]) {
    if (initialPlayer != null) {
      attachPlayer(initialPlayer);
    }
  }

  void attachPlayer(Player? player) {
    if (identical(_player, player)) return;
    _playingSub?.cancel();
    _playingSub = null;
    _posSub?.cancel();
    _posSub = null;
    _player = player;

    if (player == null) {
      playbackState.add(
        playbackState.value.copyWith(
          controls: const [],
          processingState: AudioProcessingState.idle,
          playing: false,
          updatePosition: Duration.zero,
        ),
      );
      return;
    }

    _playingSub = player.stream.playing.listen((playing) {
      final active = _player;
      if (active == null) return;
      playbackState.add(
        playbackState.value.copyWith(
          controls: [
            MediaControl.skipToPrevious,
            playing ? MediaControl.pause : MediaControl.play,
            MediaControl.skipToNext,
            MediaControl.stop,
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
          androidCompactActionIndices: const [0, 1, 2],
          processingState: AudioProcessingState.ready,
          playing: playing,
          updatePosition: active.state.position,
          speed: active.state.rate,
        ),
      );
    });

    _posSub = player.stream.position.listen((pos) {
      if (_player == null) return;
      playbackState.add(playbackState.value.copyWith(updatePosition: pos));
    });
  }

  void updateCurrentMedia({
    required String id,
    required String title,
    Duration? duration,
  }) {
    mediaItem.add(
      MediaItem(
        id: id,
        title: title,
        album: 'AuraMPV 本地媒体',
        duration: duration,
      ),
    );
  }

  @override
  Future<void> play() async => _player?.play();

  @override
  Future<void> pause() async => _player?.pause();

  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  @override
  Future<void> skipToNext() async {
    if (onSkipNext != null) {
      onSkipNext!();
    } else {
      await _player?.next();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (onSkipPrevious != null) {
      onSkipPrevious!();
    } else {
      await _player?.previous();
    }
  }

  @override
  Future<void> stop() async {
    if (onStopRequested != null) {
      onStopRequested!();
    } else {
      await _player?.stop();
    }
  }
}
