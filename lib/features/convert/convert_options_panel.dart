import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../core/ffmpeg/command_builder.dart';
import '../../core/models/options.dart';
import '../../ui/widgets.dart';

/// Quality/format/encoder controls shared by the Media page (batch) and the
/// Editor export tab. Pure view over [options]; changes go to [onChanged].
class ConvertOptionsPanel extends StatelessWidget {
  const ConvertOptionsPanel({super.key, required this.options, required this.onChanged, this.trimmed = false, this.hasEdits = false});
  final ConvertOptions options;
  final ValueChanged<ConvertOptions> onChanged;
  final bool trimmed;
  final bool hasEdits;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final o = options;
    final copy = o.quality == QualityMode.lossless;
    final caps = c.caps;
    void set(ConvertOptions n) => onChanged(caps.sanitize(n.normalized()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Quality', style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 6),
        for (final q in QualityMode.values.where(caps.qualities.contains))
          _QualityTile(
            mode: q,
            selected: o.quality == q,
            disabledReason: q == QualityMode.lossless && hasEdits ? 'Not available with crop/rotate/speed edits' : null,
            onTap: () => set(o.copyWith(quality: q)),
          ),
        if (o.quality == QualityMode.custom) ...[
          const SizedBox(height: 8),
          Field(
            label: 'Constant quality: ${o.customQuality}  (lower = better, larger)',
            child: Slider(
              value: o.customQuality.toDouble().clamp(0, o.codec == VideoCodec.av1 || o.codec == VideoCodec.vp9 ? 63 : 51),
              min: 0,
              max: o.codec == VideoCodec.av1 || o.codec == VideoCodec.vp9 ? 63 : 51,
              divisions: o.codec == VideoCodec.av1 || o.codec == VideoCodec.vp9 ? 63 : 51,
              label: '${o.customQuality}',
              onChanged: (v) => set(o.copyWith(customQuality: v.round())),
            ),
          ),
        ],
        if (o.quality == QualityMode.targetSize) ...[
          const SizedBox(height: 8),
          Field(
            label: 'Target size (MB)',
            help: 'Applies to each output file. Audio bitrate is included.',
            child: _NumberField(
              key: const ValueKey('targetSize'),
              value: o.targetSizeMb,
              onChanged: (v) => set(o.copyWith(targetSizeMb: v.clamp(0.5, 100000))),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Field(
                label: 'Format',
                child: Choice<OutputContainer>(
                  value: o.container,
                  items: OutputContainer.values.where(caps.containers.contains).toList(),
                  label: (v) => v.label,
                  onChanged: (v) => set(o.copyWith(container: v)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Field(
                label: 'Video codec',
                child: Choice<VideoCodec>(
                  value: o.codec,
                  items: VideoCodec.values.where(caps.codecs.contains).toList(),
                  label: (v) => v.label,
                  enabled: (v) => o.container.supportedCodecs.contains(v),
                  onChanged: copy ? null : (v) => set(o.copyWith(codec: v)),
                ),
              ),
            ),
          ],
        ),
        if (!copy) ...[
          const SizedBox(height: 4),
          Text(o.codec.hint, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          if (!caps.backendChoice && !caps.cpuPresets)
            Text('Encoded with this device’s hardware encoder (MediaCodec).', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          if (caps.backendChoice || caps.cpuPresets)
            Row(
              children: [
                Expanded(
                  child: Field(
                    label: 'Encoder',
                    child: Choice<EncoderBackend>(
                      value: o.backend,
                      items: EncoderBackend.values,
                      label: (v) => c.backendAvailable(o.codec, v) ? v.label : '${v.label} (n/a)',
                      enabled: (v) => c.backendAvailable(o.codec, v) && CommandBuilder.encoderName(o.codec, v) != null,
                      onChanged: (v) => set(o.copyWith(backend: v)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Field(
                    label: 'Speed',
                    child: Choice<String>(
                      value: o.cpuPreset,
                      items: ConvertOptions.cpuPresets,
                      label: (v) => switch (v) {
                        'ultrafast' => 'Fastest',
                        'veryfast' => 'Very fast',
                        'faster' => 'Faster',
                        'fast' => 'Fast',
                        'medium' => 'Medium',
                        'slow' => 'Slow (smaller)',
                        'slower' => 'Slower',
                        _ => 'Slowest (smallest)',
                      },
                      onChanged: (v) => set(o.copyWith(cpuPreset: v)),
                    ),
                  ),
                ),
              ],
            ),
          if (o.backend.isHardware)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'If the GPU encoder fails, the job retries automatically on CPU.',
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              trimmed
                  ? 'Stream copy keeps the exact original quality. Cuts snap to the nearest keyframe.'
                  : 'Stream copy keeps the exact original quality — only the container changes.',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: Field(
                label: 'Audio',
                child: Choice<AudioMode>(
                  value: o.audio,
                  items: AudioMode.values.where(caps.audioModes.contains).toList(),
                  label: (v) => v.label,
                  onChanged: (v) => set(o.copyWith(audio: v)),
                ),
              ),
            ),
            if (caps.audioBitrate) const SizedBox(width: 10),
            if (caps.audioBitrate)
              Expanded(
                flex: 2,
                child: Field(
                  label: 'Bitrate',
                  child: Choice<int>(
                    value: o.audioBitrateKbps,
                    items: const [96, 128, 160, 192, 256, 320],
                    label: (v) => '$v kbps',
                    onChanged: o.audio == AudioMode.none || o.audio == AudioMode.copy ? null : (v) => set(o.copyWith(audioBitrateKbps: v)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (caps.tenBit && !copy && o.codec != VideoCodec.h264)
          _Toggle(
            label: '10-bit color',
            help: 'Smoother gradients, slightly smaller. Some older TVs can’t play it.',
            value: o.tenBit,
            onChanged: (v) => set(o.copyWith(tenBit: v)),
          ),
        if (caps.subtitles)
          _Toggle(
            label: 'Keep subtitles',
            help: 'Preserved in MKV output.',
            value: o.keepSubtitles,
            onChanged: (v) => set(o.copyWith(keepSubtitles: v)),
          ),
        if (caps.metadataToggle)
          _Toggle(
            label: 'Keep metadata & chapters',
            value: o.keepMetadata,
            onChanged: (v) => set(o.copyWith(keepMetadata: v)),
          ),
        if (!copy)
          _Toggle(
            label: 'Keep original if not smaller',
            help: 'Deletes the output when compression doesn’t save space.',
            value: o.keepOriginalIfLarger,
            onChanged: (v) => set(o.copyWith(keepOriginalIfLarger: v)),
          ),
      ],
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({required this.mode, required this.selected, required this.onTap, this.disabledReason});
  final QualityMode mode;
  final bool selected;
  final VoidCallback onTap;
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final enabled = disabledReason == null;
    final icon = switch (mode) {
      QualityMode.lossless => Icons.verified_rounded,
      QualityMode.visuallyLossless => Icons.diamond_outlined,
      QualityMode.high => Icons.high_quality_outlined,
      QualityMode.balanced => Icons.balance_rounded,
      QualityMode.small => Icons.compress_rounded,
      QualityMode.custom => Icons.tune_rounded,
      QualityMode.targetSize => Icons.straighten_rounded,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? AppTokens.of(context).infoMuted.withValues(alpha: .22) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.elementAll,
          side: selected
              ? BorderSide(color: AppTokens.of(context).focusRing.withValues(alpha: .7), width: 1.5)
              : BorderSide(color: AppTokens.of(context).border),
        ),
        child: InkWell(
          borderRadius: Radii.elementAll,
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Opacity(
              opacity: enabled ? 1 : 0.45,
              child: Row(
                children: [
                  Icon(icon, size: 18, color: selected ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(mode.label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                            ),
                            if (mode == QualityMode.visuallyLossless) ...[const SizedBox(width: 6), const StatusChip(label: 'Recommended', tone: Tone.info)],
                          ],
                        ),
                        Text(disabledReason ?? mode.hint, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  if (selected) Icon(Icons.check_rounded, size: 18, color: t.colorScheme.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.label, required this.value, required this.onChanged, this.help});
  final String label;
  final String? help;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 13)),
                  if (help != null) Text(help!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            Transform.scale(
              scale: 0.8,
              child: Switch(value: value, onChanged: onChanged),
            ),
          ],
        ),
      ),
    );
  }
}

/// Numeric text field that only commits valid positive numbers.
class _NumberField extends StatefulWidget {
  const _NumberField({super.key, required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;
  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final TextEditingController _ctl = TextEditingController(text: _fmt(widget.value));
  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _ctl,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
    decoration: const InputDecoration(suffixText: 'MB'),
    onChanged: (s) {
      final v = double.tryParse(s);
      if (v != null && v > 0) widget.onChanged(v);
    },
  );
}
