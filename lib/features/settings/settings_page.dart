import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/theme.dart';
import '../../core/models/options.dart';
import '../../ui/widgets.dart';
import '../library/library_page.dart' show outputLocationText;
import 'ai_settings_section.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final s = c.settings;
    final out = s.output;
    void setOut(OutputSettings o) => c.updateSettings(s.copyWith(output: o));
    final compact = isCompact(context);
    final suffixField = Field(
      label: 'File name suffix',
      help: 'e.g. “_small” → video_small.mp4',
      child: _TextSetting(
        key: const ValueKey('suffix'),
        value: out.suffix,
        onChanged: (v) => setOut(out.copyWith(suffix: v)),
      ),
    );
    final policyField = Field(
      label: 'If the file already exists',
      child: Choice<OverwritePolicy>(
        value: out.overwrite,
        items: OverwritePolicy.values,
        label: (v) => v.label,
        onChanged: (v) => setOut(out.copyWith(overwrite: v)),
      ),
    );

    return ListView(
      padding: compact ? const EdgeInsets.fromLTRB(Space.s4, Space.s4, Space.s4, Space.s6) : const EdgeInsets.fromLTRB(Space.s8, Space.s6, Space.s8, Space.s8),
      children: [
        Padding(
          padding: EdgeInsets.only(left: compact ? Space.s1 : 0),
          child: const PageHeader(title: 'Settings', subtitle: 'Where files go, the AI assistant, how jobs run and how Reelsmith looks'),
        ),
        const SizedBox(height: Space.s6),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionCard(
                  title: 'Output',
                  icon: Icons.folder_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!c.caps.customOutputFolder)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.perm_media_outlined),
                          title: const Text('Saved to your shared folders'),
                          subtitle: Text(outputLocationText(c)),
                        )
                      else ...[
                        Field(
                          label: 'Save converted files to',
                          child: Choice<OutputLocation>(
                            value: out.location,
                            items: OutputLocation.values,
                            label: (v) => v.label,
                            onChanged: (v) => setOut(out.copyWith(location: v)),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (c.caps.customOutputFolder && out.location == OutputLocation.subfolder)
                        Field(
                          label: 'Subfolder name',
                          child: _TextSetting(
                            key: const ValueKey('subfolder'),
                            value: out.subfolderName,
                            onChanged: (v) => setOut(out.copyWith(subfolderName: v)),
                          ),
                        ),
                      if (c.caps.customOutputFolder && out.location == OutputLocation.custom)
                        Row(
                          children: [
                            Expanded(child: Text(out.customFolder ?? 'No folder chosen', overflow: TextOverflow.ellipsis)),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              onPressed: () async {
                                final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Output folder');
                                if (dir != null) setOut(out.copyWith(customFolder: dir));
                              },
                              child: const Text('Choose…'),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      if (compact) ...[
                        suffixField,
                        const SizedBox(height: 12),
                        policyField,
                      ] else
                        Row(
                          children: [
                            Expanded(child: suffixField),
                            const SizedBox(width: 12),
                            Expanded(child: policyField),
                          ],
                        ),
                      const SizedBox(height: 6),
                      Text('Source files are never overwritten.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s4),
                const SizedBox(height: Space.s4),
                SectionCard(
                  title: 'Behaviour',
                  icon: Icons.tune_rounded,
                  child: Column(
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Include sub-folders when adding a folder'),
                        value: s.recursiveScan,
                        onChanged: (v) => c.updateSettings(s.copyWith(recursiveScan: v)),
                      ),
                      if (c.caps.revealInFolder)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Open the output folder when the queue finishes'),
                          value: s.openFolderWhenDone,
                          onChanged: (v) => c.updateSettings(s.copyWith(openFolderWhenDone: v)),
                        ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Parallel jobs', style: t.textTheme.bodyLarge),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          c.caps.backendChoice
                              ? 'Running 2–3 jobs helps on CPUs with many cores or with GPU encoders.'
                              : 'Phones have few hardware encoders; 1 job at a time is usually fastest.',
                          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 1, label: Text('1')),
                            ButtonSegment(value: 2, label: Text('2')),
                            ButtonSegment(value: 3, label: Text('3')),
                            ButtonSegment(value: 4, label: Text('4')),
                          ],
                          selected: {s.concurrency},
                          onSelectionChanged: (v) => c.updateSettings(s.copyWith(concurrency: v.first)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s4),
                SectionCard(
                  title: 'Appearance',
                  icon: Icons.palette_outlined,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), label: Text('System')),
                        ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                        ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
                      ],
                      selected: {s.themeMode},
                      onSelectionChanged: (v) => c.updateSettings(s.copyWith(themeMode: v.first)),
                    ),
                  ),
                ),
                const SizedBox(height: Space.s4),
                const AiSettingsSection(),
                const SizedBox(height: Space.s4),
                SectionCard(
                  title: 'Encoders',
                  icon: Icons.memory_rounded,
                  child: c.caps.backendChoice ? _EncoderMatrix(controller: c) : _DeviceEncoders(controller: c),
                ),
                const SizedBox(height: Space.s4),
                SectionCard(
                  title: 'About',

                  icon: Icons.info_outline_rounded,
                  child: Row(
                    children: [
                      const BrandMark(size: 48),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${Brand.name} 2.1', style: t.textTheme.titleMedium),
                            Text(Brand.tagline, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                            const SizedBox(height: 4),
                            SelectableText(c.toolMessage, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => showLicensePage(
                          context: context,
                          applicationName: Brand.name,
                          applicationVersion: '2.1.0',
                          applicationIcon: const Padding(padding: EdgeInsets.all(8), child: BrandMark(size: 56)),
                        ),
                        child: const Text('Licenses'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EncoderMatrix extends StatelessWidget {
  const _EncoderMatrix({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (controller.toolStatus != ToolStatus.ready) return Text(controller.toolMessage);
    final rows = [VideoCodec.h264, VideoCodec.hevc, VideoCodec.av1];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          columnWidths: const {0: FlexColumnWidth(1.4)},
          children: [
            TableRow(
              children: [
                const SizedBox(),
                for (final b in EncoderBackend.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(b.label, style: t.textTheme.labelMedium),
                  ),
              ],
            ),
            for (final codec in rows)
              TableRow(
                children: [
                  Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(codec.label)),
                  for (final b in EncoderBackend.values)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: controller.backendAvailable(codec, b)
                          ? Icon(Icons.check_circle_rounded, color: AppTokens.of(context).success, size: 18)
                          : Icon(Icons.remove_circle_outline_rounded, color: t.colorScheme.outline, size: 18),
                    ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'GPU encoders are tested with a real encode at startup. If one fails mid-job, Reelsmith retries on the CPU.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              await controller.redetect();
            },
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Re-detect'),
          ),
        ),
      ],
    );
  }
}

class _TextSetting extends StatefulWidget {
  const _TextSetting({super.key, required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  State<_TextSetting> createState() => _TextSettingState();
}

class _TextSettingState extends State<_TextSetting> {
  late final _ctl = TextEditingController(text: widget.value);
  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _ctl, onChanged: widget.onChanged);
}

/// Android: which video encoders this device has (MediaCodec).
class _DeviceEncoders extends StatelessWidget {
  const _DeviceEncoders({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final caps = controller.caps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final codec in const [VideoCodec.h264, VideoCodec.hevc, VideoCodec.av1])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                caps.codecs.contains(codec)
                    ? Icon(Icons.check_circle_rounded, color: AppTokens.of(context).success, size: 18)
                    : Icon(Icons.remove_circle_outline_rounded, color: t.colorScheme.outline, size: 18),
                const SizedBox(width: 10),
                Text(codec.label),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Text(
          'Video is encoded with the device’s MediaCodec encoders via Media3 Transformer; GIFs and snapshots are made on-device.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
