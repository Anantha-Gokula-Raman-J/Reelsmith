import 'dart:io';

import '../engine/media_engine.dart';
import '../ffmpeg/command_builder.dart';
import '../models/edit_spec.dart';
import '../models/media_info.dart';
import '../models/options.dart';
import '../util/path_utils.dart';
import '../util/time_format.dart';
import 'job.dart';

/// Turns user intent (media + options) into [Job]s with planned output paths.
///
/// Output path rules (see docs/harness/SPECS.md §Output naming):
///  * never equal to an input path (source files are never overwritten) —
///    this job's input and every `protectedPaths` entry (other library
///    items, inputs of unfinished jobs), whatever the overwrite policy,
///  * never equal to another unfinished job's output ([reserved]),
///  * `rename` policy appends ` (2)`, ` (3)`… ; `skip` yields a skipped job.
class JobFactory {
  JobFactory({MediaCommandFactory builder = const CommandBuilder(), bool Function(String path)? exists, String Function()? tempDir, this.roots})
    : _builder = builder,
      _exists = exists ?? ((p) => File(p).existsSync() || Directory(p).existsSync()),
      _tempDir = tempDir ?? (() => Directory.systemTemp.path);

  MediaCommandFactory _builder;
  final bool Function(String) _exists;
  String Function() _tempDir;

  /// Fixed output folders (Android). When set, [OutputSettings.location]
  /// is ignored: videos → `roots.videos`, images/GIFs → `roots.pictures`,
  /// audio → `roots.music`.
  OutputRoots? roots;
  int _seq = 0;

  MediaCommandFactory get builder => _builder;

  /// Called when the engine is ready (FFmpeg on Windows, Media3 on Android).
  void configure({required MediaCommandFactory builder, required String Function() tempDir, OutputRoots? roots}) {
    _builder = builder;
    _tempDir = tempDir;
    this.roots = roots;
  }

  String _id() => '${DateTime.now().microsecondsSinceEpoch}-${_seq++}';

  String outputDirFor(String input, OutputSettings out, {JobKind kind = JobKind.convert}) {
    final r = roots;
    if (r != null) {
      return switch (kind) {
        JobKind.convert || JobKind.merge => r.videos,
        JobKind.gif || JobKind.snapshot || JobKind.frames => r.pictures,
        JobKind.audio => r.music,
      };
    }
    return switch (out.location) {
      OutputLocation.sameFolder => dirName(input),
      OutputLocation.custom when (out.customFolder?.trim().isNotEmpty ?? false) => out.customFolder!.trim(),
      _ => joinPath(dirName(input), sanitizeFileName(out.subfolderName.trim().isEmpty ? 'Converted' : out.subfolderName)),
    };
  }

  /// Returns the planned path, or null when the policy says skip.
  String? planOutput({
    required String input,
    required String stem,
    required String extension,
    required OutputSettings out,
    required Set<String> reserved,
    List<String> otherInputs = const [],
    JobKind kind = JobKind.convert,
  }) {
    final dir = outputDirFor(input, out, kind: kind);
    var name = sanitizeFileName('$stem${out.suffix}');
    var desired = joinPath(dir, '$name.$extension');
    // Every protected source: this job's input plus [otherInputs] (the whole
    // library and the inputs of unfinished jobs, passed by AppController).
    final inputs = [input, ...otherInputs];
    if (inputs.any((i) => samePath(i, desired))) {
      name = sanitizeFileName('$stem${out.suffix} (compressed)');
      desired = joinPath(dir, '$name.$extension');
    }
    // A source path counts as claimed like a reserved output, so even the
    // overwrite policy never targets another source file (rule 3).
    final blocked = {...reserved, ...inputs};
    final claimed = blocked.any((r) => samePath(r, desired));
    switch (out.overwrite) {
      case OverwritePolicy.overwrite:
        return claimed ? uniquePath(desired, reserved: blocked, exists: _exists) : desired;
      case OverwritePolicy.skip:
        if (_exists(desired)) return null;
        return claimed ? uniquePath(desired, reserved: blocked, exists: _exists) : desired;
      case OverwritePolicy.rename:
        return uniquePath(desired, reserved: blocked, exists: _exists);
    }
  }

  Job _skipped(JobKind kind, MediaInfo media, String reason) => Job(
    id: _id(),
    kind: kind,
    title: media.name,
    inputPaths: [media.path],
    outputPath: '',
    command: const BuiltCommand(args: [], expectedDuration: Duration.zero),
    status: JobStatus.skipped,
    message: reason,
  );

  Job _failed(JobKind kind, MediaInfo media, String reason) => Job(
    id: _id(),
    kind: kind,
    title: media.name,
    inputPaths: [media.path],
    outputPath: '',
    command: const BuiltCommand(args: [], expectedDuration: Duration.zero),
    status: JobStatus.failed,
    message: reason,
  );

  /// Convert/compress one file. Builds a CPU fallback when a hardware
  /// encoder is selected.
  Job convert({
    required MediaInfo media,
    required ConvertOptions options,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
    EditSpec edit = EditSpec.empty,
  }) {
    final o = options.normalized();
    final output = planOutput(
      input: media.path,
      stem: baseName(media.name),
      extension: o.container.extension,
      out: out,
      reserved: reserved,
      otherInputs: [...protectedPaths],
    );
    if (output == null) return _skipped(JobKind.convert, media, 'Output already exists');
    try {
      final cmd = builder.convert(media: media, options: o, output: output, edit: edit);
      BuiltCommand? fallback;
      if (o.backend.isHardware && o.quality != QualityMode.lossless) {
        fallback = builder.convert(
          media: media,
          options: o.copyWith(backend: EncoderBackend.cpu),
          output: output,
          edit: edit,
        );
      }
      final trimmed = edit.trim != null && !edit.trim!.coversAll(media.duration);
      return Job(
        id: _id(),
        kind: JobKind.convert,
        title: media.name,
        subtitle: '${o.container.label} · ${o.quality == QualityMode.lossless ? 'stream copy' : o.codec.label} · ${o.quality.label}',
        inputPaths: [media.path],
        outputPath: output,
        command: cmd,
        fallback: fallback,
        sourceSize: media.sizeBytes,
        // Only meaningful when compressing the whole file.
        keepOriginalIfLarger: o.keepOriginalIfLarger && !trimmed && o.quality != QualityMode.lossless && !edit.needsVideoFilter,
      );
    } on CommandException catch (e) {
      return _failed(JobKind.convert, media, e.message);
    }
  }

  Job animated({
    required MediaInfo media,
    required GifOptions gif,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
    EditSpec edit = EditSpec.empty,
  }) {
    final output = planOutput(
      input: media.path,
      stem: baseName(media.name),
      extension: gif.format.extension,
      out: out,
      reserved: reserved,
      otherInputs: [...protectedPaths],
      kind: JobKind.gif,
    );
    if (output == null) return _skipped(JobKind.gif, media, 'Output already exists');
    try {
      return Job(
        id: _id(),
        kind: JobKind.gif,
        title: media.name,
        subtitle: '${gif.format.label} · ${gif.fps} fps · ${gif.width > 0 ? '${gif.width}px' : 'source width'}',
        inputPaths: [media.path],
        outputPath: output,
        command: builder.animated(media: media, gif: gif, output: output, edit: edit),
      );
    } on CommandException catch (e) {
      return _failed(JobKind.gif, media, e.message);
    }
  }

  Job snapshot({
    required MediaInfo media,
    required Duration at,
    required SnapshotFormat format,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
    EditSpec edit = EditSpec.empty,
  }) {
    final stamp = formatClock(at, millis: true).replaceAll(':', '-').replaceAll('.', '_');
    final output = planOutput(
      input: media.path,
      stem: '${baseName(media.name)}_$stamp',
      kind: JobKind.snapshot,
      extension: format.extension,
      out: out.copyWith(overwrite: out.overwrite == OverwritePolicy.skip ? OverwritePolicy.rename : out.overwrite),
      reserved: reserved,
      otherInputs: [...protectedPaths],
    )!;
    return Job(
      id: _id(),
      kind: JobKind.snapshot,
      title: fileName(output),
      subtitle: 'Frame at ${formatClock(at, millis: true)}',
      inputPaths: [media.path],
      outputPath: output,
      command: builder.snapshot(input: media.path, at: at, format: format, output: output, edit: edit),
    );
  }

  Job frames({
    required MediaInfo media,
    required Duration every,
    required SnapshotFormat format,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
    EditSpec edit = EditSpec.empty,
  }) {
    final dir = uniquePath(
      joinPath(outputDirFor(media.path, out, kind: JobKind.frames), sanitizeFileName('${baseName(media.name)}_frames')),
      reserved: {...reserved, ...protectedPaths},
      exists: _exists,
    );
    try {
      return Job(
        id: _id(),
        kind: JobKind.frames,
        title: media.name,
        subtitle: 'Every ${(every.inMilliseconds / 1000).toStringAsFixed(1)} s · ${format.label}',
        inputPaths: [media.path],
        outputPath: dir,
        outputIsDirectory: true,
        command: builder.frameSequence(media: media, every: every, format: format, outputPattern: builder.sequencePattern(dir, format.extension), edit: edit),
      );
    } on CommandException catch (e) {
      return _failed(JobKind.frames, media, e.message);
    }
  }

  Job audio({
    required MediaInfo media,
    required AudioExportFormat format,
    required int bitrateKbps,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
    EditSpec edit = EditSpec.empty,
  }) {
    final output = planOutput(
      input: media.path,
      stem: baseName(media.name),
      extension: format.extension,
      out: out,
      reserved: reserved,
      otherInputs: [...protectedPaths],
      kind: JobKind.audio,
    );
    if (output == null) return _skipped(JobKind.audio, media, 'Output already exists');
    try {
      return Job(
        id: _id(),
        kind: JobKind.audio,
        title: media.name,
        subtitle: 'Audio · ${format.label}',
        inputPaths: [media.path],
        outputPath: output,
        command: builder.extractAudio(media: media, format: format, output: output, bitrateKbps: bitrateKbps, edit: edit),
      );
    } on CommandException catch (e) {
      return _failed(JobKind.audio, media, e.message);
    }
  }

  Job merge({
    required List<MediaInfo> inputs,
    required bool reencode,
    required ConvertOptions options,
    required OutputSettings out,
    required Set<String> reserved,
    Iterable<String> protectedPaths = const [],
  }) {
    final first = inputs.first;
    // Fixed roots (Android) always produce MP4; content URIs have no extension.
    final ext = roots != null
        ? 'mp4'
        : (reencode ? options.normalized().container.extension : (extensionOf(first.path).isEmpty ? 'mkv' : extensionOf(first.path)));
    final output = planOutput(
      input: first.path,
      stem: '${baseName(first.name)}_merged',
      kind: JobKind.merge,
      extension: ext,
      out: out.copyWith(overwrite: out.overwrite == OverwritePolicy.skip ? OverwritePolicy.rename : out.overwrite),
      reserved: reserved,
      otherInputs: [...inputs.map((m) => m.path), ...protectedPaths],
    )!;
    try {
      final cmd = reencode
          ? builder.mergeReencode(inputs: inputs, options: options, output: output)
          : builder.mergeCopy(inputs: inputs, listFile: joinPath(_tempDir(), 'concat_${_seq++}_${DateTime.now().millisecondsSinceEpoch}.txt'), output: output);
      BuiltCommand? fallback;
      if (reencode && options.backend.isHardware) {
        fallback = builder.mergeReencode(
          inputs: inputs,
          options: options.copyWith(backend: EncoderBackend.cpu),
          output: output,
        );
      }
      return Job(
        id: _id(),
        kind: JobKind.merge,
        title: '${inputs.length} videos → ${fileName(output)}',
        subtitle: reencode ? 'Re-encode merge' : 'Fast merge (stream copy)',
        inputPaths: inputs.map((m) => m.path).toList(),
        outputPath: output,
        command: cmd,
        fallback: fallback,
      );
    } on CommandException catch (e) {
      return _failed(JobKind.merge, first, e.message);
    }
  }
}
