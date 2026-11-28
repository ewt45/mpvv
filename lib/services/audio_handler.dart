import 'package:audio_service/audio_service.dart';
import 'package:media_kit/media_kit.dart';

class AuraAudioHandler extends BaseAudioHandler with SeekHandler {
  final Player player;

  AuraAudioHandler(this.player) {
    player.stream.playing.listen((playing) {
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
          updatePosition: player.state.position,
          speed: player.state.rate,
        ),
      );
    });

    player.stream.position.listen((pos) {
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
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> skipToNext() => player.next();

  @override
  Future<void> skipToPrevious() => player.previous();

  @override
  Future<void> stop() => player.stop();
}
