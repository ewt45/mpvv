import 'package:aurampv_ffmpeg/aurampv_ffmpeg.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../controllers/app_controller.dart';
import '../models/media_models.dart';
import 'mpv_settings_sheet.dart';
import 'shortcut_utils.dart';

class AppSettingsSheet extends StatefulWidget {
  final AuraAppController controller;
  final VoidCallback? onApplied;
  final ValueChanged<bool>? onRecordingShortcutChanged;

  const AppSettingsSheet({
    super.key,
    required this.controller,
    this.onApplied,
    this.onRecordingShortcutChanged,
  });

  @override
  State<AppSettingsSheet> createState() => _AppSettingsSheetState();
}

class _AppSettingsSheetState extends State<AppSettingsSheet> {
  int _tabIndex = 0; // 0: 常规与界面, 1: 快捷键, 2: 引擎与 mpv.conf
  String? _recordingBindingId;
  final FocusNode _recorderFocusNode = FocusNode();

  @override
  void dispose() {
    if (_recordingBindingId != null) {
      widget.onRecordingShortcutChanged?.call(false);
    }
    _recorderFocusNode.dispose();
    super.dispose();
  }

  void _startRecording(String bindingId) {
    setState(() => _recordingBindingId = bindingId);
    widget.onRecordingShortcutChanged?.call(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _recorderFocusNode.requestFocus();
      }
    });
  }

  void _stopRecording() {
    if (_recordingBindingId != null) {
      setState(() => _recordingBindingId = null);
      widget.onRecordingShortcutChanged?.call(false);
    }
  }

  Future<void> _assignShortcutCombo(String bindingId, String combo) async {
    final c = widget.controller;
    final current = c.preferences.shortcuts;
    final updated = current.map((item) {
      if (item.id == bindingId) {
        return item.copyWith(keyCombo: combo);
      }
      if (combo.isNotEmpty && item.keyCombo == combo) {
        return item.copyWith(keyCombo: '');
      }
      return item;
    }).toList();
    await c.updatePreferences(c.preferences.copyWith(shortcuts: updated));
  }

  Future<void> _confirmAndAssignShortcutCombo(
    String bindingId,
    String combo,
  ) async {
    if (combo.isEmpty) {
      await _assignShortcutCombo(bindingId, '');
      return;
    }

    final shortcuts = widget.controller.preferences.shortcuts;
    ShortcutBinding? targetItem;
    ShortcutBinding? conflictItem;
    for (final item in shortcuts) {
      if (item.id == bindingId) {
        targetItem = item;
      } else if (item.keyCombo == combo) {
        conflictItem = item;
      }
    }

    if (conflictItem == null) {
      await _assignShortcutCombo(bindingId, combo);
      return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('快捷键冲突提醒'),
        content: Text(
          '按键「${formatShortcutDisplay(combo)}」已被「${conflictItem!.label}」绑定。\n\n'
          '继续替换将清空原操作上的按键绑定，并改用于「${targetItem?.label ?? '当前操作'}」，是否确认？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认替换'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await _assignShortcutCombo(bindingId, combo);
    }
  }

  Future<void> _updateMpvBinding(
    ShortcutBinding target, {
    String? label,
    String? mpvCommand,
  }) async {
    final c = widget.controller;
    final updated = c.preferences.shortcuts
        .map(
          (item) => item.id == target.id
              ? item.copyWith(label: label, mpvCommand: mpvCommand)
              : item,
        )
        .toList();
    await c.updatePreferences(c.preferences.copyWith(shortcuts: updated));
  }

  Future<void> _deleteMpvBinding(String id) async {
    final c = widget.controller;
    final updated =
        c.preferences.shortcuts.where((item) => item.id != id).toList();
    await c.updatePreferences(c.preferences.copyWith(shortcuts: updated));
  }

  Future<void> _showMpvCommandEditorDialog({ShortcutBinding? existing}) async {
    final labelCtrl = TextEditingController(
      text: existing?.label ?? '自定义 mpv 命令',
    );
    final cmdCtrl = TextEditingController(
      text: existing?.mpvCommand ?? 'cycle sub',
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? '新增 mpv 层快捷键' : '编辑 mpv 命令'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(
                labelText: '功能名称',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: cmdCtrl,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'mpv command',
                hintText: '例如: cycle sub / add sub-delay 0.1 / screenshot',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in const [
                  'cycle sub',
                  'cycle audio',
                  'screenshot',
                  'add sub-delay 0.1',
                  r'show-text "${filename}" 2000',
                ])
                  ActionChip(
                    label: Text(
                      preset,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                    onPressed: () => cmdCtrl.text = preset,
                  ),
              ],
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
            child: const Text('保存'),
          ),
        ],
      ),
    );

    final nextLabel = labelCtrl.text.trim();
    final nextCmd = cmdCtrl.text.trim();
    labelCtrl.dispose();
    cmdCtrl.dispose();

    if (confirmed != true || nextCmd.isEmpty) return;

    final c = widget.controller;
    if (existing != null) {
      await _updateMpvBinding(
        existing,
        label: nextLabel.isEmpty ? nextCmd : nextLabel,
        mpvCommand: nextCmd,
      );
    } else {
      final created = ShortcutBinding(
        id: 'mpv.custom_${DateTime.now().microsecondsSinceEpoch}',
        layer: ShortcutLayer.mpv,
        label: nextLabel.isEmpty ? nextCmd : nextLabel,
        keyCombo: '',
        mpvCommand: nextCmd,
      );
      await c.updatePreferences(
        c.preferences.copyWith(shortcuts: [...c.preferences.shortcuts, created]),
      );
      _startRecording(created.id);
    }
  }

  KeyEventResult _handleRecorderKeyEvent(FocusNode node, KeyEvent event) {
    if (_recordingBindingId == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _stopRecording();
      return KeyEventResult.handled;
    }

    final combo = canonicalizeKeyCombo(event.logicalKey);
    if (combo == null) {
      return KeyEventResult.handled;
    }

    final targetId = _recordingBindingId!;
    _stopRecording();
    _confirmAndAssignShortcutCombo(targetId, combo);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final prefs = c.preferences;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text('常规'),
                    icon: Icon(Icons.settings_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('快捷键'),
                    icon: Icon(Icons.keyboard_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: 2,
                    label: Text('mpv 引擎'),
                    icon: Icon(Icons.tune_rounded, size: 16),
                  ),
                ],
                selected: {_tabIndex},
                onSelectionChanged: (s) {
                  _stopRecording();
                  setState(() => _tabIndex = s.first);
                },
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: switch (_tabIndex) {
                0 => _buildGeneralTab(context, c, prefs),
                1 => _buildShortcutsTab(context, c, prefs),
                _ => MpvSettingsSheet(
                    controller: c,
                    includeAppPreferences: false,
                    onApplied: widget.onApplied,
                  ),
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildGeneralTab(
    BuildContext context,
    AuraAppController c,
    MpvPreferences prefs,
  ) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          '界面与播放行为',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('深色影院主题'),
          value: prefs.useDarkTheme,
          onChanged: (v) =>
              c.updatePreferences(prefs.copyWith(useDarkTheme: v)),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('切出应用自动进入画中画 (PiP)'),
          value: prefs.autoPipOnBackground,
          onChanged: (v) =>
              c.updatePreferences(prefs.copyWith(autoPipOnBackground: v)),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('后台音频继续播放'),
          value: prefs.backgroundAudioEnabled,
          onChanged: (v) =>
              c.updatePreferences(prefs.copyWith(backgroundAudioEnabled: v)),
        ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('当前播放循环方式'),
          subtitle: Text(
            prefs.playbackLoopMode.label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
          ),
          trailing: DropdownButton<PlaybackLoopMode>(
            value: prefs.playbackLoopMode,
            underline: const SizedBox.shrink(),
            onChanged: (mode) {
              if (mode != null) {
                c.setPlaybackLoopMode(mode);
              }
            },
            items: [
              for (final mode in PlaybackLoopMode.values)
                DropdownMenuItem(
                  value: mode,
                  child: Text(mode.label),
                ),
            ],
          ),
        ),
        if (prefs.playbackLoopMode.isQueueLoopMode)
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('播放失败时暂停'),
              subtitle: Text(
                '队列连播期间若当前媒体缺失或播放失败，暂停播放并展开控制层与队列提醒',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              value: prefs.pauseOnPlaybackFailure,
              onChanged: (v) => c.updatePreferences(
                prefs.copyWith(pauseOnPlaybackFailure: v),
              ),
            ),
          ),
        const Divider(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                '长按右键倍速倍率',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Text(
              '${prefs.longPressSpeedRate.toStringAsFixed(1)}x',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '短按方向右键快进 5 秒，长按进入临时倍速播放，松开恢复原倍速。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final rateOpt in const [1.5, 2.0, 2.5, 3.0])
              ChoiceChip(
                label: Text('${rateOpt.toStringAsFixed(1)}x'),
                selected: (prefs.longPressSpeedRate - rateOpt).abs() < 0.05,
                onSelected: (_) => c.updatePreferences(
                  prefs.copyWith(longPressSpeedRate: rateOpt),
                ),
              ),
          ],
        ),
        const Divider(height: 24),
        FilledButton.tonalIcon(
          onPressed: () async {
            final fallbackPath = await c.openAppDataDirectory();
            if (fallbackPath != null && context.mounted) {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('应用数据目录'),
                  content: SelectableText(fallbackPath),
                  actions: [
                    TextButton(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: fallbackPath));
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('复制路径'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('确定'),
                    ),
                  ],
                ),
              );
            }
          },
          icon: const Icon(Icons.folder_open),
          label: const Text('打开应用数据目录'),
        ),
        const Divider(height: 24),
        Text(
          '开源协议与第三方声明',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'AuraMPV 主程序遵循 GNU GPL v3.0 开源协议。片段剪辑与转码通过自建 FFI 动态库 libaurampv_ffmpeg.so 静态集成 LGPL FFmpeg C 库、SVT-AV1、dav1d 与 zlib，不含非自由及闭源模块。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => _showOpenSourceNoticesDialog(context),
                  icon: const Icon(Icons.description_outlined, size: 16),
                  label: const Text('查看 FFmpeg 与第三方开源声明'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showOpenSourceNoticesDialog(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final nativeSummary = AurampvFfmpeg.licenseSummary();
    final noticeText = '''
AuraMPV 遵循 GNU General Public License v3.0 (GPL-3.0) 开源协议。

【片段剪辑与转码核心 (aurampv_ffmpeg FFI)】
$nativeSummary

• 输出支持：无损复制 (MKV)、转码压缩 MKV (libsvtav1 视频重编码 + 其余轨道直拷)、调色板 GIF、动态 AVIF (libsvtav1)。
• 输入支持：FFmpeg 内置解复用/解码器与静态 libdav1d (AV1)，已移除 libx264 与所有 nonfree 组件。
• 编译隔离：仅静态编译 libavformat / libavcodec / libavfilter / libswscale / libswresample / libavutil（--disable-programs --disable-doc --disable-shared --enable-static --enable-version3），并通过符号隐藏封装于 libaurampv_ffmpeg.so。

【其他核心原生与开源依赖】
• mpv / libmpv (media_kit): LGPL-2.1+ / GPL-2.0+
• material_ui / path / path_provider / crypto / http / intl: BSD-3-Clause
• sqflite / sqflite_common_ffi: BSD-2-Clause
• file_picker / xml / audio_service / floating / window_manager: MIT
• dynamic_color / desktop_drop: Apache-2.0

完整协议正文与构建参数详情请参阅仓库根目录 LICENSE 与 README.md。
'''.trim();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('开源协议与第三方声明'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: SelectableText(
              noticeText,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.5,
                  ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: noticeText));
              Navigator.of(ctx).pop();
            },
            child: const Text('复制声明'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutsTab(
    BuildContext context,
    AuraAppController c,
    MpvPreferences prefs,
  ) {
    final cs = Theme.of(context).colorScheme;
    final appShortcuts =
        prefs.shortcuts.where((s) => s.layer == ShortcutLayer.app).toList();
    final mpvShortcuts =
        prefs.shortcuts.where((s) => s.layer == ShortcutLayer.mpv).toList();

    return Focus(
      focusNode: _recorderFocusNode,
      onKeyEvent: _handleRecorderKeyEvent,
      onFocusChange: (hasFocus) {
        if (!hasFocus && _recordingBindingId != null) {
          _stopRecording();
        }
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '点击按键徽章即可重新绑定',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  _stopRecording();
                  c.updatePreferences(
                    prefs.copyWith(shortcuts: kDefaultShortcutBindings),
                  );
                },
                icon: const Icon(Icons.restore, size: 16),
                label: const Text('恢复默认'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '应用层快捷键（含界面与基础播放控制）',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          for (final item in appShortcuts)
            _buildShortcutRow(context, item, isMpvLayer: false),
          const Divider(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  'mpv 层快捷键（自定义 mpv command）',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () {
                  _stopRecording();
                  _showMpvCommandEditorDialog();
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('新增命令'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (mpvShortcuts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                '暂无自定义 mpv 命令快捷键，可点击右上角「新增命令」添加。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ),
          for (final item in mpvShortcuts)
            _buildShortcutRow(context, item, isMpvLayer: true),
        ],
      ),
    );
  }

  Widget _buildShortcutRow(
    BuildContext context,
    ShortcutBinding item, {
    required bool isMpvLayer,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isRecording = _recordingBindingId == item.id;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isRecording
              ? cs.primary
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                ),
                if (isMpvLayer)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: InkWell(
                      onTap: () {
                        _stopRecording();
                        _showMpvCommandEditorDialog(existing: item);
                      },
                      child: Text(
                        item.mpvCommand.isEmpty
                            ? '点击设置 mpv 命令'
                            : item.mpvCommand,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: cs.primary,
                            ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => isRecording
                ? _stopRecording()
                : _startRecording(item.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: isRecording
                    ? cs.primary
                    : (item.keyCombo.isEmpty
                        ? cs.surfaceContainerHigh
                        : cs.primaryContainer.withValues(alpha: 0.75)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isRecording
                    ? '输入按键... （按 ESC 取消）'
                    : (item.keyCombo.isEmpty
                        ? '点击绑定'
                        : formatShortcutDisplay(item.keyCombo)),
                style: TextStyle(
                  fontFamily: isRecording || item.keyCombo.isEmpty
                      ? null
                      : 'monospace',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isRecording
                      ? cs.onPrimary
                      : (item.keyCombo.isEmpty
                          ? cs.onSurfaceVariant
                          : cs.onPrimaryContainer),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: item.keyCombo.isEmpty ? '未绑定快捷键' : '清除快捷键',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: item.keyCombo.isEmpty
                ? null
                : () {
                    _stopRecording();
                    _assignShortcutCombo(item.id, '');
                  },
            icon: const Icon(Icons.backspace_outlined),
          ),
          if (isMpvLayer)
            IconButton(
              tooltip: '删除此命令',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: () {
                _stopRecording();
                _deleteMpvBinding(item.id);
              },
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
    );
  }
}
