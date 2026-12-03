import 'package:material_ui/material_ui.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';

class QueueAddSplitButton extends StatelessWidget {
  final AuraPlayerController controller;
  final VoidCallback onMediaOpened;

  const QueueAddSplitButton({
    super.key,
    required this.controller,
    required this.onMediaOpened,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 32,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () async {
                final opened = await controller.pickFiles();
                if (opened) {
                  onMediaOpened();
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 16, color: cs.onPrimaryContainer),
                    const SizedBox(width: 4),
                    Text(
                      '添加文件',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: cs.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              width: 1,
              height: 18,
              color: cs.onPrimaryContainer.withValues(alpha: 0.22),
            ),
            PopupMenuButton<String>(
              tooltip: '更多添加方式',
              offset: const Offset(0, 34),
              onSelected: (value) async {
                if (value == 'folder') {
                  final opened = await controller.pickFolder();
                  if (opened) {
                    onMediaOpened();
                  }
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'folder',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.create_new_folder_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('扫描文件夹'),
                    ],
                  ),
                ),
              ],
              child: SizedBox(
                width: 28,
                height: 32,
                child: Center(
                  child: Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 18,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class QueueHistorySheet extends StatelessWidget {
  final AuraPlayerController controller;
  final int tabIndex;
  final ValueChanged<int> onTabChanged;
  final VoidCallback onMediaOpened;
  final bool keepOpenOnQueueItemTap;

  const QueueHistorySheet({
    super.key,
    required this.controller,
    required this.tabIndex,
    required this.onTabChanged,
    required this.onMediaOpened,
    this.keepOpenOnQueueItemTap = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = controller;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SegmentedButton<int>(
              segments: [
                ButtonSegment(
                  value: 0,
                  label: Text('播放队列 (${c.playlist.length})'),
                  icon: const Icon(Icons.queue_music_rounded),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('历史断点 (${c.history.length})'),
                  icon: const Icon(Icons.history),
                ),
              ],
              selected: {tabIndex},
              onSelectionChanged: (s) => onTabChanged(s.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tabIndex == 0
                        ? '共 ${c.playlist.length} 项'
                        : '共 ${c.history.length} 条记录',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                if (tabIndex == 0) ...[
                  QueueAddSplitButton(
                    controller: c,
                    onMediaOpened: onMediaOpened,
                  ),
                  const SizedBox(width: 4),
                ],
                TextButton.icon(
                  onPressed: (tabIndex == 0
                          ? c.playlist.isEmpty
                          : c.history.isEmpty)
                      ? null
                      : () {
                          if (tabIndex == 0) {
                            c.clearPlaylist();
                          } else {
                            c.clearHistory();
                          }
                        },
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: Text(tabIndex == 0 ? '清空队列' : '清空历史'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: tabIndex == 0
                ? (c.playlist.isEmpty
                    ? const Center(child: Text('播放队列为空'))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: c.playlist.length,
                        itemBuilder: (_, idx) {
                          final item = c.playlist[idx];
                          final active = item.path == c.currentItem?.path;
                          final isMissing = c.isMediaMissing(item.path);
                          final dimmedColor =
                              cs.onSurface.withValues(alpha: 0.42);
                          return ListTile(
                            selected: active,
                            selectedTileColor: cs.primaryContainer.withValues(
                              alpha: 0.35,
                            ),
                            leading: Icon(
                              item.kind == MediaKind.audio
                                  ? Icons.music_note
                                  : Icons.movie_outlined,
                              color: isMissing
                                  ? cs.onSurface.withValues(alpha: 0.38)
                                  : (active ? cs.primary : null),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: isMissing
                                  ? TextStyle(
                                      color: dimmedColor,
                                      decoration: TextDecoration.lineThrough,
                                      decorationColor:
                                          cs.onSurface.withValues(alpha: 0.48),
                                    )
                                  : null,
                            ),
                            subtitle: Text(
                              item.folderPath,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: isMissing
                                        ? cs.onSurface.withValues(alpha: 0.38)
                                        : null,
                                  ),
                            ),
                            trailing: IconButton(
                              tooltip: '从队列移除',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () => c.removeFromPlaylist(item),
                            ),
                            onTap: () async {
                              final opened = await c.openMedia(
                                item,
                                fromQueueDrawer: true,
                              );
                              if (opened && !keepOpenOnQueueItemTap) {
                                onMediaOpened();
                              }
                            },
                          );
                        },
                      ))
                : (c.history.isEmpty
                    ? const Center(child: Text('暂无播放历史与断点记录'))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: c.history.length,
                        itemBuilder: (_, i) {
                          final item = c.history[i];
                          final posMin = (item.lastPositionMs ~/ 60000)
                              .toString()
                              .padLeft(2, '0');
                          final posSec = ((item.lastPositionMs ~/ 1000) % 60)
                              .toString()
                              .padLeft(2, '0');
                          final active = item.path == c.currentItem?.path;
                          final isMissing = c.isMediaMissing(item.path);
                          final dimmedColor =
                              cs.onSurface.withValues(alpha: 0.42);
                          return ListTile(
                            selected: active,
                            selectedTileColor: cs.primaryContainer.withValues(
                              alpha: 0.35,
                            ),
                            leading: Icon(
                              Icons.history,
                              color: isMissing
                                  ? cs.onSurface.withValues(alpha: 0.38)
                                  : (active ? cs.primary : null),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: isMissing
                                  ? TextStyle(
                                      color: dimmedColor,
                                      decoration: TextDecoration.lineThrough,
                                      decorationColor:
                                          cs.onSurface.withValues(alpha: 0.48),
                                    )
                                  : null,
                            ),
                            subtitle: Text(
                              '断点续播位置: $posMin:$posSec',
                              style: isMissing
                                  ? TextStyle(
                                      color:
                                          cs.onSurface.withValues(alpha: 0.38),
                                    )
                                  : null,
                            ),
                            trailing: Icon(
                              Icons.play_arrow_rounded,
                              color: isMissing
                                  ? cs.onSurface.withValues(alpha: 0.38)
                                  : null,
                            ),
                            onTap: () async {
                              final opened = await c.openMedia(
                                item,
                                resume: true,
                                fromQueueDrawer: true,
                              );
                              if (opened) {
                                onMediaOpened();
                              }
                            },
                          );
                        },
                      )),
          ),
        ],
      ),
    );
  }
}
