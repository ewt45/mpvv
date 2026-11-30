import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../controllers/player_controller.dart';
import '../models/media_models.dart';

class MpvSettingsSheet extends StatefulWidget {
  final AuraPlayerController controller;
  final VoidCallback? onApplied;
  final bool includeAppPreferences;

  const MpvSettingsSheet({
    super.key,
    required this.controller,
    this.onApplied,
    this.includeAppPreferences = false,
  });

  @override
  State<MpvSettingsSheet> createState() => _MpvSettingsSheetState();
}

class _MpvSettingsSheetState extends State<MpvSettingsSheet> {
  late TextEditingController _confController;

  @override
  void initState() {
    super.initState();
    _confController = TextEditingController(
      text: widget.controller.preferences.rawMpvConf,
    );
  }

  @override
  void dispose() {
    _confController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final prefs = c.preferences;
        final f = prefs.filters;

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'mpv 引擎、画面比例与滤镜调校',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                DropdownMenu<String>(
                  key: ValueKey(prefs.hwdecMode),
                  initialSelection: prefs.hwdecMode,
                  expandedInsets: EdgeInsets.zero,
                  selectOnly: true,
                  label: const Text('硬件解码 (hwdec)'),
                  inputDecorationTheme: const InputDecorationTheme(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  dropdownMenuEntries: const [
                    DropdownMenuEntry(
                      value: 'auto-safe',
                      label: 'auto-safe (推荐自动安全硬件解码)',
                    ),
                    DropdownMenuEntry(
                      value: 'vaapi',
                      label: 'vaapi (Linux Intel/AMD)',
                    ),
                    DropdownMenuEntry(
                      value: 'nvdec',
                      label: 'nvdec (Linux NVIDIA)',
                    ),
                    DropdownMenuEntry(
                      value: 'mediacodec',
                      label: 'mediacodec (Android 硬解)',
                    ),
                    DropdownMenuEntry(
                      value: 'no',
                      label: 'no (强制软件解码)',
                    ),
                  ],
                  onSelected: (val) {
                    if (val != null) {
                      c.updatePreferences(prefs.copyWith(hwdecMode: val));
                    }
                  },
                ),
                const SizedBox(height: 12),
                SegmentedButton<AspectMode>(
                  segments: const [
                    ButtonSegment(value: AspectMode.fit, label: Text('适应')),
                    ButtonSegment(value: AspectMode.fill, label: Text('填充')),
                    ButtonSegment(
                      value: AspectMode.ratio16x9,
                      label: Text('16:9'),
                    ),
                    ButtonSegment(
                      value: AspectMode.ratio21x9,
                      label: Text('21:9'),
                    ),
                    ButtonSegment(
                      value: AspectMode.ratio4x3,
                      label: Text('4:3'),
                    ),
                  ],
                  selected: {prefs.aspectMode},
                  onSelectionChanged: (s) =>
                      c.updatePreferences(prefs.copyWith(aspectMode: s.first)),
                ),
                const SizedBox(height: 16),
                _filterSlider(
                  '亮度 (${f.brightness.round()})',
                  f.brightness,
                  (v) => c.updatePreferences(
                    prefs.copyWith(filters: f.copyWith(brightness: v)),
                  ),
                ),
                _filterSlider(
                  '对比度 (${f.contrast.round()})',
                  f.contrast,
                  (v) => c.updatePreferences(
                    prefs.copyWith(filters: f.copyWith(contrast: v)),
                  ),
                ),
                _filterSlider(
                  '饱和度 (${f.saturation.round()})',
                  f.saturation,
                  (v) => c.updatePreferences(
                    prefs.copyWith(filters: f.copyWith(saturation: v)),
                  ),
                ),
                _filterSlider(
                  'Gamma (${f.gamma.round()})',
                  f.gamma,
                  (v) => c.updatePreferences(
                    prefs.copyWith(filters: f.copyWith(gamma: v)),
                  ),
                ),
                if (widget.includeAppPreferences) ...[
                  SwitchListTile(
                    dense: true,
                    title: const Text('切出应用自动进入画中画 (PiP)'),
                    value: prefs.autoPipOnBackground,
                    onChanged: (v) => c.updatePreferences(
                      prefs.copyWith(autoPipOnBackground: v),
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    title: const Text('深色影院主题'),
                    value: prefs.useDarkTheme,
                    onChanged: (v) =>
                        c.updatePreferences(prefs.copyWith(useDarkTheme: v)),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'mpv.conf 参数透传',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _confController,
                  maxLines: 6,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: 'hwdec=auto-safe\nvideo-sync=display-resample',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => c.updatePreferences(
                          prefs.copyWith(filters: const VideoFilterSettings()),
                        ),
                        child: const Text('重置滤镜'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          c.updatePreferences(
                            prefs.copyWith(rawMpvConf: _confController.text),
                          );
                          if (widget.onApplied != null) {
                            widget.onApplied!();
                          } else {
                            Navigator.of(context).maybePop();
                          }
                        },
                        child: const Text('应用 mpv.conf'),
                      ),
                    ),
                  ],
                ),
                if (widget.includeAppPreferences) ...[
                  const SizedBox(height: 12),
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
                                  Clipboard.setData(
                                    ClipboardData(text: fallbackPath),
                                  );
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
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _filterSlider(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Slider(value: value, min: -50, max: 50, onChanged: onChanged),
      ],
    );
  }
}
