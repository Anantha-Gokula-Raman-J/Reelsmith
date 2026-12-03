import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../ai/providers.dart';
import '../models/options.dart';

/// Persisted preferences (`%LOCALAPPDATA%\Reelsmith\settings.json`).
/// Unknown/corrupt values fall back to defaults instead of crashing.
class AppSettings {
  const AppSettings({
    this.convert = const ConvertOptions(),
    this.output = const OutputSettings(),
    this.gif = const GifOptions(),
    this.snapshotFormat = SnapshotFormat.png,
    this.audioFormat = AudioExportFormat.mp3,
    this.audioBitrateKbps = 192,
    this.concurrency = 1,
    this.themeMode = ThemeMode.system,
    this.recursiveScan = false,
    this.openFolderWhenDone = false,
    this.backendAutoSelected = false,
    this.aiMode = AiMode.offline,
    this.aiModels = const {},
    this.aiCustomBaseUrl = '',
    this.aiLocalOnly = false,
  });

  final ConvertOptions convert;
  final OutputSettings output;
  final GifOptions gif;
  final SnapshotFormat snapshotFormat;
  final AudioExportFormat audioFormat;
  final int audioBitrateKbps;
  final int concurrency;
  final ThemeMode themeMode;
  final bool recursiveScan;
  final bool openFolderWhenDone;

  /// Set after the first hardware probe picked a GPU backend, so we don't
  /// override a user's later explicit choice of CPU.
  final bool backendAutoSelected;

  /// Assistant backend chosen in Settings (keys live in the SecretStore, never here).
  final AiMode aiMode;

  /// Model id per provider; missing → the provider's default.
  final Map<AiMode, String> aiModels;

  /// Base URL of the "Other provider" (OpenAI-compatible) service.
  final String aiCustomBaseUrl;

  /// "Never use online AI": forces the on-device assistant.
  final bool aiLocalOnly;

  /// Mode actually used: on-device when [aiLocalOnly].
  AiMode get aiEffectiveMode => aiLocalOnly ? AiMode.offline : aiMode;

  /// Model id for [mode] (stored choice, else the provider default).
  String aiModelFor(AiMode mode) => aiModels[mode] ?? AiProviders.forMode(mode).defaultModel;

  AppSettings copyWith({
    ConvertOptions? convert,
    OutputSettings? output,
    GifOptions? gif,
    SnapshotFormat? snapshotFormat,
    AudioExportFormat? audioFormat,
    int? audioBitrateKbps,
    int? concurrency,
    ThemeMode? themeMode,
    bool? recursiveScan,
    bool? openFolderWhenDone,
    bool? backendAutoSelected,
    AiMode? aiMode,
    Map<AiMode, String>? aiModels,
    String? aiCustomBaseUrl,
    bool? aiLocalOnly,
  }) => AppSettings(
    convert: convert ?? this.convert,
    output: output ?? this.output,
    gif: gif ?? this.gif,
    snapshotFormat: snapshotFormat ?? this.snapshotFormat,
    audioFormat: audioFormat ?? this.audioFormat,
    audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
    concurrency: (concurrency ?? this.concurrency).clamp(1, 4),
    themeMode: themeMode ?? this.themeMode,
    recursiveScan: recursiveScan ?? this.recursiveScan,
    openFolderWhenDone: openFolderWhenDone ?? this.openFolderWhenDone,
    backendAutoSelected: backendAutoSelected ?? this.backendAutoSelected,
    aiMode: aiMode ?? this.aiMode,
    aiModels: aiModels == null ? this.aiModels : Map.unmodifiable(aiModels),
    aiCustomBaseUrl: (aiCustomBaseUrl ?? this.aiCustomBaseUrl).trim(),
    aiLocalOnly: aiLocalOnly ?? this.aiLocalOnly,
  );

  /// Copy with [model] stored for [mode] (ignored when the provider doesn't allow it).
  AppSettings withAiModel(AiMode mode, String model) {
    final m = model.trim();
    if (!AiProviders.allows(AiProviders.forMode(mode), m)) return this;
    return copyWith(aiModels: {...aiModels, mode: m});
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'convert': convert.toJson(),
    'output': output.toJson(),
    'gif': {'format': gif.format.name, 'fps': gif.fps, 'width': gif.width, 'maxColors': gif.maxColors, 'dither': gif.dither.name, 'loop': gif.loop},
    'snapshotFormat': snapshotFormat.name,
    'audioFormat': audioFormat.name,
    'audioBitrateKbps': audioBitrateKbps,
    'concurrency': concurrency,
    'themeMode': themeMode.name,
    'recursiveScan': recursiveScan,
    'openFolderWhenDone': openFolderWhenDone,
    'backendAutoSelected': backendAutoSelected,
    'ai': {
      'mode': aiMode.name,
      'models': {for (final e in aiModels.entries) e.key.name: e.value},
      'customBaseUrl': aiCustomBaseUrl,
      'localOnly': aiLocalOnly,
    },
  };

  static Map<AiMode, String> _aiModelsFromJson(Object? j) {
    if (j is! Map) return const {};
    final out = <AiMode, String>{};
    for (final e in j.entries) {
      final mode = AiMode.values.where((m) => m.name == e.key).firstOrNull;
      final model = e.value is String ? (e.value as String).trim() : null;
      if (mode == null || mode == AiMode.offline || model == null) continue;
      if (AiProviders.allows(AiProviders.forMode(mode), model)) out[mode] = model;
    }
    return Map.unmodifiable(out);
  }

  static T _byName<T extends Enum>(List<T> values, Object? name, T fallback) => values.firstWhere((v) => v.name == name, orElse: () => fallback);

  factory AppSettings.fromJson(Map<String, Object?> j) {
    const d = AppSettings();
    final g = (j['gif'] as Map?)?.cast<String, Object?>() ?? const {};
    final ai = j['ai'] is Map ? (j['ai'] as Map).cast<String, Object?>() : const <String, Object?>{};
    final baseUrl = ai['customBaseUrl'] is String ? (ai['customBaseUrl'] as String).trim() : '';
    return AppSettings(
      convert: j['convert'] is Map ? ConvertOptions.fromJson((j['convert'] as Map).cast()) : d.convert,
      output: j['output'] is Map ? OutputSettings.fromJson((j['output'] as Map).cast()) : d.output,
      gif: GifOptions(
        format: _byName(AnimatedFormat.values, g['format'], d.gif.format),
        fps: ((g['fps'] as num?)?.toInt() ?? d.gif.fps).clamp(1, 50),
        width: (g['width'] as num?)?.toInt() ?? d.gif.width,
        maxColors: ((g['maxColors'] as num?)?.toInt() ?? d.gif.maxColors).clamp(2, 256),
        dither: _byName(GifDither.values, g['dither'], d.gif.dither),
        loop: g['loop'] as bool? ?? d.gif.loop,
      ),
      snapshotFormat: _byName(SnapshotFormat.values, j['snapshotFormat'], d.snapshotFormat),
      audioFormat: _byName(AudioExportFormat.values, j['audioFormat'], d.audioFormat),
      audioBitrateKbps: ((j['audioBitrateKbps'] as num?)?.toInt() ?? d.audioBitrateKbps).clamp(32, 512),
      concurrency: ((j['concurrency'] as num?)?.toInt() ?? d.concurrency).clamp(1, 4),
      themeMode: _byName(ThemeMode.values, j['themeMode'], d.themeMode),
      recursiveScan: j['recursiveScan'] as bool? ?? d.recursiveScan,
      openFolderWhenDone: j['openFolderWhenDone'] as bool? ?? d.openFolderWhenDone,
      backendAutoSelected: j['backendAutoSelected'] as bool? ?? d.backendAutoSelected,
      aiMode: _byName(AiMode.values, ai['mode'], d.aiMode),
      aiModels: _aiModelsFromJson(ai['models']),
      aiCustomBaseUrl: baseUrl.length > 500 ? '' : baseUrl,
      aiLocalOnly: ai['localOnly'] is bool ? ai['localOnly'] as bool : d.aiLocalOnly,
    );
  }
}

class SettingsStore {
  SettingsStore(this.path);
  final String path;

  AppSettings load() {
    try {
      final f = File(path);
      if (!f.existsSync()) return const AppSettings();
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return const AppSettings();
      return AppSettings.fromJson(j.cast());
    } catch (_) {
      return const AppSettings();
    }
  }

  void save(AppSettings s) {
    try {
      final f = File(path);
      f.parent.createSync(recursive: true);
      final tmp = File('$path.tmp')..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(s.toJson()));
      if (f.existsSync()) f.deleteSync();
      tmp.renameSync(path);
    } catch (_) {
      // Non-fatal: settings just won't persist this time.
    }
  }
}
