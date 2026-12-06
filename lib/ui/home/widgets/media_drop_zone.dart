import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

class MediaDropZone extends StatefulWidget {
  final Widget child;
  final Future<void> Function(List<String> paths) onPathsDropped;
  final String hintText;
  final bool enabled;

  const MediaDropZone({
    super.key,
    required this.child,
    required this.onPathsDropped,
    this.hintText = '松开以播放媒体、扫描目录或挂载字幕/弹幕',
    this.enabled = true,
  });

  @override
  State<MediaDropZone> createState() => _MediaDropZoneState();
}

class _MediaDropZoneState extends State<MediaDropZone> {
  bool _isDraggingFiles = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return DropTarget(
      enable: widget.enabled,
      onDragEntered: (_) {
        if (!_isDraggingFiles) {
          setState(() => _isDraggingFiles = true);
        }
      },
      onDragExited: (_) {
        if (_isDraggingFiles) {
          setState(() => _isDraggingFiles = false);
        }
      },
      onDragDone: (details) async {
        if (_isDraggingFiles) {
          setState(() => _isDraggingFiles = false);
        }
        final droppedPaths = details.files
            .map((f) => f.path)
            .where((path) => path.isNotEmpty)
            .toList();
        if (droppedPaths.isEmpty) return;
        await widget.onPathsDropped(droppedPaths);
      },
      child: Stack(
        children: [
          widget.child,
          if (_isDraggingFiles)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: cs.scrim.withValues(alpha: 0.65),
                  child: Center(
                    child: Card.filled(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 24,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.file_download_outlined,
                              size: 48,
                              color: cs.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              widget.hintText,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
