import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'viewmodels/home_viewmodel.dart';
import 'widgets/media_drop_zone.dart';
import '../shared/widgets/queue_history_sheet.dart';
import '../player/player_screen.dart';
import '../player/viewmodels/player_viewmodel.dart';

class HomeScreen extends StatefulWidget {
  final HomeViewModel viewModel;
  final String? initialMediaPath;

  const HomeScreen({
    super.key,
    required this.viewModel,
    this.initialMediaPath,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _landingDrawerOpen = false;
  bool? _lastLandingWide;
  int _landingQueueTabIndex = 0;

  @override
  void initState() {
    super.initState();
    widget.viewModel.missingMediaNoticeNotifier
        .addListener(_onMissingMediaNotice);

    final startupPath = widget.initialMediaPath;
    if (startupPath != null && startupPath.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(widget.viewModel.openStartupMediaPath(startupPath));
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    if (_lastLandingWide != isWide) {
      _lastLandingWide = isWide;
      _landingDrawerOpen = isWide;
    }
  }

  @override
  void dispose() {
    widget.viewModel.missingMediaNoticeNotifier
        .removeListener(_onMissingMediaNotice);
    super.dispose();
  }

  void _onMissingMediaNotice() {
    final notice = widget.viewModel.missingMediaNoticeNotifier.value;
    if (!mounted || notice == null) return;

    final fileName = notice.fileName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;

      void copyFileName() {
        unawaited(Clipboard.setData(ClipboardData(text: fileName)));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  '已复制文件名：$fileName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 2),
              ),
            );
        });
      }

      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            content: InkWell(
              onTap: copyFileName,
              child: Text(
                '媒体文件不存在：$fileName',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            action: SnackBarAction(
              label: '复制文件名',
              onPressed: copyFileName,
            ),
          ),
        );
    });
  }

  Future<bool> _confirmOpenUnknownFiles(List<String> unknownPaths) async {
    if (!mounted || unknownPaths.isEmpty) return false;
    final fileNames = unknownPaths.map(p.basename).toList();
    final previewNames = fileNames.length <= 3
        ? fileNames.join('、')
        : '${fileNames.take(3).join('、')} 等 ${fileNames.length} 个文件';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.help_outline_rounded),
        title: const Text('提示'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('文件格式未知。将尝试作为视频打开。'),
            const SizedBox(height: 8),
            Text(
              previewNames,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;

    return MediaDropZone(
      onPathsDropped: (paths) => vm.handleDroppedPaths(
        paths,
        confirmOpenUnknownFiles: _confirmOpenUnknownFiles,
      ),
      child: ValueListenableBuilder<PlayerViewModel?>(
        valueListenable: vm.activePlayerNotifier,
        builder: (context, session, _) {
          if (vm.isShuttingDown || vm.isDisposed) {
            return const Scaffold(
              backgroundColor: Colors.black,
              body: SizedBox.shrink(),
            );
          }
          if (session != null && !session.isClosing && !session.isDisposed) {
            return PlayerScreen(
              homeViewModel: vm,
              playerViewModel: session,
            );
          }
          return Scaffold(
            body: SafeArea(
              child: ListenableBuilder(
                listenable: vm,
                builder: (context, _) => _buildEmptyPlayLanding(vm),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyPlayLanding(HomeViewModel vm) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 720;
        final drawerWidth = isWide
            ? 400.0
            : (constraints.maxWidth * 0.88).clamp(280.0, 380.0);

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
                        child: _buildEmptyWelcomeCard(vm),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      right: 12,
                      child: _buildLandingQueueToggleButton(),
                    ),
                  ],
                ),
              ),
              if (_landingDrawerOpen)
                SizedBox(
                  width: drawerWidth,
                  child: _buildLandingQueueDrawerPanel(vm, isDockedWide: true),
                ),
            ],
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 60, 16, 24),
                child: _buildEmptyWelcomeCard(vm),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _buildLandingQueueToggleButton(),
            ),
            if (_landingDrawerOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _landingDrawerOpen = false),
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.45),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: drawerWidth,
                child: _buildLandingQueueDrawerPanel(vm, isDockedWide: false),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildLandingQueueToggleButton() {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: _landingDrawerOpen ? '收起播放队列与历史' : '打开播放队列与历史',
      child: FilledButton.tonalIcon(
        onPressed: () =>
            setState(() => _landingDrawerOpen = !_landingDrawerOpen),
        style: _landingDrawerOpen
            ? FilledButton.styleFrom(
                backgroundColor: cs.primaryContainer,
                foregroundColor: cs.onPrimaryContainer,
              )
            : null,
        icon: const Icon(Icons.queue_music_rounded, size: 18),
        label: const Text('播放队列与历史'),
      ),
    );
  }

  Widget _buildLandingQueueDrawerPanel(
    HomeViewModel vm, {
    required bool isDockedWide,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      elevation: isDockedWide ? 2 : 10,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          bottomLeft: Radius.circular(18),
        ),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              children: [
                Icon(Icons.queue_music_rounded, size: 20, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '播放队列与历史',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => setState(() => _landingDrawerOpen = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: QueueHistorySheet(
              homeViewModel: vm,
              playerViewModel: vm.activePlayer,
              tabIndex: _landingQueueTabIndex,
              onTabChanged: (idx) =>
                  setState(() => _landingQueueTabIndex = idx),
              onMediaOpened: () {},
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyWelcomeCard(HomeViewModel vm) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Card.outlined(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.movie_filter_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'AuraMPV Material 3 播放引擎',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                '支持拖拽本地音视频/文件夹/字幕/弹幕到窗口内直接播放，或点击下方按钮导入。',
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () async => vm.pickFiles(),
                    icon: const Icon(Icons.file_open),
                    label: const Text('打开媒体文件'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () async => vm.pickFolder(),
                    icon: const Icon(Icons.folder_open),
                    label: const Text('扫描文件夹'),
                  ),
                  if (vm.history.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () async => vm.resumeLastPlayback(),
                      icon: const Icon(Icons.history),
                      label: const Text('继续上次播放'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
