import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import '../controllers/player_controller.dart';

class TracksChaptersSheet extends StatefulWidget {
  final AuraPlayerController controller;

  const TracksChaptersSheet({super.key, required this.controller});

  @override
  State<TracksChaptersSheet> createState() => _TracksChaptersSheetState();
}

class _TracksChaptersSheetState extends State<TracksChaptersSheet> {
  final TextEditingController _searchController = TextEditingController();
  int _tabIndex = 0;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text('音轨/字幕'),
                    icon: Icon(Icons.audiotrack),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('章节'),
                    icon: Icon(Icons.bookmarks_outlined),
                  ),
                  ButtonSegment(
                    value: 2,
                    label: Text('弹弹play'),
                    icon: Icon(Icons.chat_bubble_outline),
                  ),
                ],
                selected: {_tabIndex},
                onSelectionChanged: (s) => setState(() => _tabIndex = s.first),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: switch (_tabIndex) {
                    0 => _buildTracksTab(c),
                    1 => _buildChaptersTab(c),
                    _ => _buildDanmakuTab(c),
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTracksTab(AuraPlayerController c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('字幕轨道', style: Theme.of(context).textTheme.titleSmall),
            FilledButton.tonalIcon(
              onPressed: c.pickExternalSubtitle,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('加载外挂字幕'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        RadioGroup<String>(
          groupValue: c.currentTrack.subtitle.id,
          onChanged: (selectedId) {
            if (selectedId == null) return;
            if (selectedId == 'no') {
              c.player.setSubtitleTrack(SubtitleTrack.no());
              return;
            }
            for (final track in c.tracks.subtitle) {
              if (track.id == selectedId) {
                c.player.setSubtitleTrack(track);
                break;
              }
            }
          },
          child: Column(
            children: [
              ...c.tracks.subtitle.map(
                (track) => RadioListTile<String>(
                  dense: true,
                  title: Text(track.title ?? track.language ?? track.id),
                  subtitle: track.language != null ? Text(track.language!) : null,
                  value: track.id,
                ),
              ),
              const RadioListTile<String>(
                dense: true,
                title: Text('关闭字幕'),
                value: 'no',
              ),
            ],
          ),
        ),
        const Divider(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('音频轨道', style: Theme.of(context).textTheme.titleSmall),
            FilledButton.tonalIcon(
              onPressed: c.pickExternalAudio,
              icon: const Icon(Icons.library_music, size: 18),
              label: const Text('外挂音轨'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        RadioGroup<String>(
          groupValue: c.currentTrack.audio.id,
          onChanged: (selectedId) {
            if (selectedId == null) return;
            for (final track in c.tracks.audio) {
              if (track.id == selectedId) {
                c.player.setAudioTrack(track);
                break;
              }
            }
          },
          child: Column(
            children: c.tracks.audio
                .map(
                  (track) => RadioListTile<String>(
                    dense: true,
                    title: Text(track.title ?? track.language ?? track.id),
                    subtitle:
                        track.language != null ? Text(track.language!) : null,
                    value: track.id,
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildChaptersTab(AuraPlayerController c) {
    if (c.chapters.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text('当前媒体未包含内嵌章节信息')),
      );
    }
    return Column(
      children: c.chapters.map((ch) {
        final active = c.currentChapter?.start == ch.start;
        final mins = ch.start.inMinutes.toString().padLeft(2, '0');
        final secs = (ch.start.inSeconds % 60).toString().padLeft(2, '0');
        return ListTile(
          selected: active,
          leading: Text(
            '$mins:$secs',
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          title: Text(ch.title),
          onTap: () => c.player.seek(ch.start),
        );
      }).toList(),
    );
  }

  Widget _buildDanmakuTab(AuraPlayerController c) {
    final cfg = c.danmakuConfig;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text('启用弹幕渲染'),
          subtitle: Text(
            c.danmakuStatus ?? '当前已加载 ${c.danmakuList.length} 条弹幕',
          ),
          value: cfg.enabled,
          onChanged: (v) => c.updateDanmakuConfig(cfg.copyWith(enabled: v)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: c.isMatchingDanmaku
                  ? null
                  : c.matchDandanplayForCurrent,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('特征值自动匹配'),
            ),
            FilledButton.tonalIcon(
              onPressed: c.pickLocalDanmakuFile,
              icon: const Icon(Icons.file_open),
              label: const Text('导入 XML / JSON'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: '搜索弹弹play 剧集',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () {
                if (_searchController.text.trim().isNotEmpty) {
                  c.searchDandanEpisodes(_searchController.text.trim());
                }
              },
              child: const Text('检索'),
            ),
          ],
        ),
        if (c.dandanCandidates.isNotEmpty) ...[
          const SizedBox(height: 8),
          ...c.dandanCandidates.take(6).map(
                (ep) => ListTile(
                  dense: true,
                  title: Text('${ep.animeTitle} · ${ep.episodeTitle}'),
                  subtitle: Text('${ep.type} · ID ${ep.episodeId}'),
                  trailing: const Icon(Icons.download_rounded),
                  onTap: () => c.loadDandanEpisode(ep),
                ),
              ),
        ],
        const Divider(height: 24),
        _sliderRow(
          label: '字号 (${cfg.fontSize.round()}px)',
          value: cfg.fontSize,
          min: 14,
          max: 36,
          onChanged: (v) => c.updateDanmakuConfig(cfg.copyWith(fontSize: v)),
        ),
        _sliderRow(
          label: '不透明度 (${(cfg.opacity * 100).round()}%)',
          value: cfg.opacity,
          min: 0.2,
          max: 1.0,
          onChanged: (v) => c.updateDanmakuConfig(cfg.copyWith(opacity: v)),
        ),
        _sliderRow(
          label: '速度倍率 (${cfg.speedMultiplier.toStringAsFixed(1)}x)',
          value: cfg.speedMultiplier,
          min: 0.5,
          max: 2.0,
          onChanged: (v) =>
              c.updateDanmakuConfig(cfg.copyWith(speedMultiplier: v)),
        ),
        _sliderRow(
          label: '同屏区域 (${(cfg.areaRatio * 100).round()}%)',
          value: cfg.areaRatio,
          min: 0.25,
          max: 1.0,
          onChanged: (v) => c.updateDanmakuConfig(cfg.copyWith(areaRatio: v)),
        ),
        _sliderRow(
          label: '时间轴偏移 (${cfg.timeOffsetSec.toStringAsFixed(1)}s)',
          value: cfg.timeOffsetSec,
          min: -10,
          max: 10,
          onChanged: (v) =>
              c.updateDanmakuConfig(cfg.copyWith(timeOffsetSec: v)),
        ),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}
