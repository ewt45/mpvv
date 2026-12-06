import 'package:material_ui/material_ui.dart';
import '../controllers/app_controller.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';

class QueueAddSplitButton extends StatelessWidget {
  final AuraAppController controller;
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

class QueueHistorySheet extends StatefulWidget {
  final AuraAppController appController;
  final AuraPlayerController? playerController;
  final int tabIndex;
  final ValueChanged<int> onTabChanged;
  final VoidCallback onMediaOpened;
  final bool keepOpenOnQueueItemTap;

  const QueueHistorySheet({
    super.key,
    required this.appController,
    this.playerController,
    required this.tabIndex,
    required this.onTabChanged,
    required this.onMediaOpened,
    this.keepOpenOnQueueItemTap = false,
  });

  @override
  State<QueueHistorySheet> createState() => _QueueHistorySheetState();
}

class _QueueHistorySheetState extends State<QueueHistorySheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.tabIndex.clamp(0, 1),
    );
  }

  @override
  void didUpdateWidget(covariant QueueHistorySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.tabIndex.clamp(0, 1);
    if (_tabController.index != nextIndex) {
      _tabController.animateTo(nextIndex);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _showSaveQueueDialog(
    BuildContext context,
    AuraAppController c,
  ) async {
    final activeSaved = c.activeSavedQueue;
    final ctrl = TextEditingController(
      text: activeSaved?.name ?? '队列 ${c.savedQueues.length + 1}',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(activeSaved == null ? '保存为命名队列' : '重命名 / 更新队列'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '队列名称',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (confirmed == true) {
      await c.saveCurrentAsQueue(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = widget.appController;
    final pCtrl = widget.playerController;
    final listenable =
        pCtrl != null ? Listenable.merge([c, pCtrl]) : c;

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final activeSaved = c.activeSavedQueue;
        final currentPath =
            pCtrl?.currentItem?.path ?? c.currentPlayingItem?.path;
        final tabIndex = widget.tabIndex.clamp(0, 1);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TabBar(
              controller: _tabController,
              onTap: widget.onTabChanged,
              dividerColor: cs.outlineVariant.withValues(alpha: 0.35),
              labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
              tabs: [
                Tab(
                  height: 44,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.queue_music_rounded, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '播放队列 (${c.playlist.length})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Tab(
                  height: 44,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.history, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '历史断点 (${c.history.length})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (tabIndex == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: PopupMenuButton<String>(
                        tooltip: '切换队列（支持多个已存队列）',
                        onSelected: (value) async {
                          if (value == '__temporary__') {
                            await c.switchToTemporaryQueue();
                          } else {
                            for (final q in c.savedQueues) {
                              if (q.id == value) {
                                await c.switchToSavedQueue(
                                  q,
                                  playFirst: false,
                                );
                                break;
                              }
                            }
                          }
                        },
                        itemBuilder: (ctx) => [
                          PopupMenuItem<String>(
                            value: '__temporary__',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.bolt_rounded,
                                  size: 16,
                                  color: activeSaved == null
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    '当前会话队列（临时，不落盘）',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (c.savedQueues.isNotEmpty)
                            const PopupMenuDivider(),
                          for (final q in c.savedQueues)
                            PopupMenuItem<String>(
                              value: q.id,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.playlist_play_rounded,
                                    size: 16,
                                    color: activeSaved?.id == q.id
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${q.name} (${q.items.length})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                activeSaved == null
                                    ? Icons.bolt_rounded
                                    : Icons.bookmarks_outlined,
                                size: 15,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  activeSaved == null
                                      ? '会话队列（临时）'
                                      : activeSaved.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 18,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: activeSaved == null ? '保存当前为持久化队列' : '重命名此队列',
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: (activeSaved == null && c.playlist.isEmpty)
                          ? null
                          : () => _showSaveQueueDialog(context, c),
                      icon: Icon(
                        activeSaved == null
                            ? Icons.bookmark_add_outlined
                            : Icons.edit_outlined,
                      ),
                    ),
                    if (activeSaved != null)
                      IconButton(
                        tooltip: '删除此已存队列',
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        onPressed: () => c.deleteSavedQueue(activeSaved.id),
                        icon: const Icon(Icons.delete_forever_outlined),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                tabIndex == 0 ? 0 : 10,
                12,
                8,
              ),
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
                      onMediaOpened: widget.onMediaOpened,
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
                            final active = item.path == currentPath;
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
                                if (opened && !widget.keepOpenOnQueueItemTap) {
                                  widget.onMediaOpened();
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
                            final active = item.path == currentPath;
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
                                item.isCompleted
                                    ? '已完成'
                                    : '上次位置: $posMin:$posSec',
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
                                  widget.onMediaOpened();
                                }
                              },
                            );
                          },
                        )),
            ),
          ],
        );
      },
    );
  }
}
