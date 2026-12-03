import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../core/models/media_info.dart';
import '../../core/models/options.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';
import '../convert/convert_options_panel.dart';

/// Media page. Hierarchy: title + selection context → primary action
/// (Add files when empty, Convert N when items exist) → bento grid of media
/// cards → secondary actions (add more, selection menu) → convert options.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    if (isCompact(context)) return _CompactLibrary(onAddFiles: onAddFiles, onAddFolder: onAddFolder);
    if (c.items.isEmpty) return _EmptyLibrary(onAddFiles: onAddFiles, onAddFolder: onAddFolder);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 1040;
        final grid = _MediaGrid(onAddFiles: onAddFiles, onAddFolder: onAddFolder);
        const panel = _ConvertPanel();
        final k = AppTokens.of(context);
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: grid),
              SizedBox(
                width: 360,
                child: Material(
                  color: k.muted,
                  shape: Border(left: BorderSide(color: k.border)),
                  child: panel,
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            Expanded(flex: 5, child: grid),
            Divider(color: k.border),
            const Expanded(flex: 5, child: panel),
          ],
        );
      },
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final ready = c.toolStatus == ToolStatus.ready;
    final failed = c.toolStatus == ToolStatus.error;
    return EmptyState(
      icon: failed ? Icons.error_outline_rounded : Icons.video_library_rounded,
      tone: failed ? Tone.error : Tone.accent,
      title: failed ? 'FFmpeg unavailable' : 'Drop videos here',
      message: failed
          ? c.toolMessage
          : 'Add a single video or a whole folder to compress, convert, trim, make GIFs or capture snapshots. Drag & drop works anywhere in the window.',
      action: FilledButton.icon(
        key: const ValueKey('addFiles'),
        onPressed: ready ? onAddFiles : null,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add files'),
      ),
      secondary: TextButton.icon(
        onPressed: ready ? onAddFolder : null,
        icon: const Icon(Icons.folder_open_outlined, size: 18),
        label: const Text('Add folder'),
      ),
    );
  }
}

class _MediaGrid extends StatelessWidget {
  const _MediaGrid({required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final usable = c.items.where((i) => i.usable).toList();
    final selected = c.selectedItems;
    final allSelected = usable.isNotEmpty && selected.length == usable.length;
    final totalBytes = selected.fold<int>(0, (s, i) => s + (i.info?.sizeBytes ?? 0));
    final totalDur = selected.fold<Duration>(Duration.zero, (s, i) => s + (i.info?.duration ?? Duration.zero));
    final n = c.items.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s8, Space.s6, Space.s6, Space.s3),
          child: PageHeader(
            title: 'Media',
            subtitle: selected.isEmpty
                ? '$n ${n == 1 ? 'video' : 'videos'} · select videos to convert them together'
                : '${selected.length} of $n selected · ${formatBytes(totalBytes)} · ${formatClock(totalDur)}',
            actions: [
              OutlinedButton.icon(onPressed: onAddFiles, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Add')),
              IconButton(tooltip: 'Add folder', onPressed: onAddFolder, icon: const Icon(Icons.create_new_folder_outlined)),
              _SelectionMenu(selected: selected),
              const SizedBox(width: Space.s1),
              PressScale(
                child: FilledButton.icon(
                  key: const ValueKey('convertSelected'),
                  onPressed: selected.isEmpty || c.toolStatus != ToolStatus.ready ? null : () => startConvert(context, selected),
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: Text(selected.length <= 1 ? 'Convert${selected.isEmpty ? '' : ' 1 video'}' : 'Convert ${selected.length} videos'),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s6, 0, Space.s6, Space.s2),
          child: Row(
            children: [
              Checkbox(
                tristate: true,
                value: allSelected ? true : (selected.isEmpty ? false : null),
                onChanged: usable.isEmpty ? null : (_) => c.selectAll(!allSelected),
              ),
              InkWell(
                borderRadius: Radii.innerAll,
                onTap: usable.isEmpty ? null : () => c.selectAll(!allSelected),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.s1, vertical: 6),
                  child: Text(allSelected ? 'Deselect all' : 'Select all', style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary)),
                ),
              ),
              const Spacer(),
              if (c.items.any((i) => i.error != null))
                TextButton.icon(
                  onPressed: () => c.removeItems(c.items.where((i) => i.error != null)),
                  icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                  label: const Text('Remove unreadable'),
                ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              const gap = Space.s4;
              const pad = Space.s8;
              final w = box.maxWidth - pad * 2;
              final cols = (w / 280).ceil().clamp(1, 6);
              final itemW = (w - gap * (cols - 1)) / cols;
              final extent = _MediaCard.heightFor(context, itemW);
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(pad, Space.s2, pad, Space.s8),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                  mainAxisExtent: extent,
                ),
                itemCount: c.items.length,
                itemBuilder: (context, i) => _MediaCard(item: c.items[i]),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SelectionMenu extends StatelessWidget {
  const _SelectionMenu({required this.selected});
  final List<LibraryItem> selected;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    void queued(int n, String what) {
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          content: Text('$n $what job${n == 1 ? '' : 's'} added to the queue'),
          action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
        ),
      );
    }

    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.library_music_outlined, size: 18),
          onPressed: selected.isEmpty ? null : () => queued(c.extractAudio(selected).length, 'audio'),
          child: Text('Extract audio (${c.settings.audioFormat.label})'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.merge_type_rounded, size: 18),
          onPressed: selected.length < 2 ? null : () => queued([c.merge(selected, reencode: false)].length, 'fast merge'),
          child: const Text('Merge selected — fast (no re-encode)'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.auto_fix_high_outlined, size: 18),
          onPressed: selected.length < 2 ? null : () => queued([c.merge(selected, reencode: true)].length, 'merge'),
          child: const Text('Merge selected — re-encode (any sources)'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.gif_box_outlined, size: 18),
          // A list literal, not a lazy `map(...).length` (which never ran animated()).
          onPressed: selected.isEmpty ? null : () => queued([for (final s in selected) c.animated(s)].length, 'GIF'),
          child: const Text('Make GIFs of whole videos'),
        ),
        const Divider(),
        MenuItemButton(
          leadingIcon: const Icon(Icons.playlist_remove_rounded, size: 18),
          onPressed: selected.isEmpty ? null : () => c.removeItems(selected),
          child: const Text('Remove selected from list'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.clear_all_rounded, size: 18),
          onPressed: () => c.removeItems(c.items.toList()),
          child: const Text('Clear list'),
        ),
      ],
      builder: (context, menu, _) =>
          IconButton(tooltip: 'More actions', onPressed: () => menu.isOpen ? menu.close() : menu.open(), icon: const Icon(Icons.more_horiz_rounded)),
    );
  }
}

String mediaSummary(MediaInfo info) {
  final parts = <String>[];
  final v = info.video;
  final size = info.displaySize;
  if (v != null && size != null) {
    parts.add('${size.$1}×${size.$2}');
    parts.add(v.codec.toUpperCase());
    if (v.fps > 0) parts.add('${v.fps.toStringAsFixed(v.fps == v.fps.roundToDouble() ? 0 : 2)} fps');
    if (v.bitDepth > 8) parts.add('${v.bitDepth}-bit');
  } else {
    parts.add('Audio only');
  }
  if (info.hasAudio) parts.add('${info.audioStreams.first.codec.toUpperCase()}${info.audioStreams.length > 1 ? ' ×${info.audioStreams.length}' : ''}');
  parts.add(formatClock(info.duration));
  parts.add(formatBytes(info.sizeBytes));
  return parts.join('  ·  ');
}

/// Technical line for a media card: resolution · codec · fps (· audio).
String mediaSpecs(MediaInfo info) {
  final v = info.video;
  final size = info.displaySize;
  return [
    if (v != null && size != null) ...[
      '${size.$1}×${size.$2}',
      v.codec.toUpperCase(),
      if (v.fps > 0) '${v.fps.toStringAsFixed(v.fps == v.fps.roundToDouble() ? 0 : 2)} fps',
    ] else
      'Audio only',
    if (info.hasAudio) info.audioStreams.first.codec.toUpperCase(),
  ].join(' · ');
}

/// Bento media card: thumbnail first (16:9), metadata under it. Hover lifts
/// the card by [Motion.hoverLift] px and zooms the poster inside its frame;
/// selection is an accent ring.
class _MediaCard extends StatefulWidget {
  const _MediaCard({required this.item});
  final LibraryItem item;

  static const _pad = Space.s1;

  /// Card height for [width] from the resolved text styles (touch-safe).
  static double heightFor(BuildContext context, double width) {
    final t = Theme.of(context).textTheme;
    double line(TextStyle? s) => (s?.fontSize ?? 14) * (s?.height ?? 1.4);
    final poster = (width - _pad * 2) * 9 / 16;
    return _pad * 2 + poster + Space.s3 + line(t.titleSmall) + 2 + line(t.bodySmall) + Space.s2 + ControlSize.sm + Space.s1 + 2;
  }

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  bool _hover = false;

  /// Keyboard focus inside the play button reveals it too.
  bool _playFocused = false;

  /// Set once a touch lands on the card: touch screens have no hover, so the
  /// play disc stays visible from then on.
  bool _touch = false;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final item = widget.item;
    final info = item.info;
    final d = Motion.of(context, Motion.fast);
    final small = IconButton.styleFrom(minimumSize: const Size(ControlSize.sm, ControlSize.sm), padding: EdgeInsets.zero, iconSize: 18);
    final sel = item.selected && item.usable;
    final touchPlatform = const {TargetPlatform.android, TargetPlatform.iOS}.contains(t.platform);
    final showPlay = item.usable && (_hover || _playFocused || _touch || touchPlatform);
    return Listener(
      onPointerDown: (e) {
        if (e.kind == PointerDeviceKind.touch && !_touch) setState(() => _touch = true);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: PressScale(
          child: AnimatedContainer(
            duration: d,
            curve: Motion.ease,
            transform: Matrix4.translationValues(0, _hover ? -Motion.hoverLift : 0, 0),
            decoration: BoxDecoration(
              color: k.card,
              borderRadius: Radii.containerAll,
              border: Border.all(color: sel ? k.accent : k.border, width: sel ? 1.5 : 1),
              boxShadow: [if (_hover) ...k.shadow(Elevation.low)],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: Radii.containerAll,
                onTap: () => c.toggleSelected(item),
                child: Padding(
                  padding: const EdgeInsets.all(_MediaCard._pad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: ClipRRect(
                          borderRadius: Radii.elementAll,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              AnimatedScale(
                                scale: _hover ? Motion.posterZoom : 1,
                                duration: Motion.of(context, Motion.medium),
                                curve: Motion.ease,
                                child: _PosterImage(item: item),
                              ),
                              if (info != null)
                                Positioned(
                                  right: Space.s2,
                                  bottom: Space.s2,
                                  child: _DurationBadge(duration: info.duration),
                                ),
                              if (item.usable)
                                Positioned(
                                  left: Space.s2,
                                  top: Space.s2,
                                  child: _SelectDot(selected: item.selected),
                                ),
                              // Play disc: revealed on hover, on keyboard focus and always on touch screens.
                              Center(
                                child: Focus(
                                  canRequestFocus: false,
                                  skipTraversal: true,
                                  onFocusChange: (f) => setState(() => _playFocused = f),
                                  child: AnimatedOpacity(
                                    key: const ValueKey('cardPlayDisc'),
                                    opacity: showPlay ? 1 : 0,
                                    duration: d,
                                    child: IconButton.filled(
                                      tooltip: 'Play',
                                      onPressed: item.usable ? () => c.openInPlayer(item) : null,
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.black.withValues(alpha: .55),
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor: Colors.transparent,
                                        minimumSize: const Size(48, 48),
                                        shape: const CircleBorder(),
                                      ),
                                      icon: const Icon(Icons.play_arrow_rounded, size: 28),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Space.s2, Space.s3, Space.s1, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Tooltip(
                              message: item.path,
                              waitDuration: const Duration(seconds: 1),
                              child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
                            ),
                            const SizedBox(height: 2),
                            if (item.probing)
                              Text('Reading media info…', maxLines: 1, style: t.textTheme.bodySmall)
                            else if (item.error != null)
                              Text(
                                item.error!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.bodySmall?.copyWith(color: k.textError),
                              )
                            else if (info != null)
                              Text(mediaSpecs(info), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall)
                            else
                              const Text(''),
                            const SizedBox(height: Space.s2),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    info == null ? '' : formatBytes(info.sizeBytes),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary),
                                  ),
                                ),
                                IconButton(
                                  style: small,
                                  tooltip: 'Open in editor (trim, GIF, snapshot)',
                                  onPressed: item.usable && (info?.hasVideo ?? false) ? () => c.openInEditor(item) : null,
                                  icon: const Icon(Icons.content_cut_rounded),
                                ),
                                IconButton(
                                  style: small,
                                  tooltip: 'Convert only this file',
                                  onPressed: item.usable
                                      ? () {
                                          final jobs = c.convert([item]);
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              persist: false,
                                              content: Text(jobs.first.status.isFinished ? jobs.first.message : 'Converting ${item.name}'),
                                              action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
                                            ),
                                          );
                                        }
                                      : null,
                                  icon: const Icon(Icons.bolt_rounded),
                                ),
                                IconButton(
                                  style: small,
                                  tooltip: 'Remove from list',
                                  onPressed: () => c.removeItems([item]),
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Poster image or a placeholder icon on the skeleton tone.
class _PosterImage extends StatelessWidget {
  const _PosterImage({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final poster = item.poster;
    return ColoredBox(
      color: k.dark ? Neutral.n20 : Neutral.n93,
      child: poster != null
          ? Image.file(File(poster), fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox())
          : Center(
              child: Icon(
                item.error != null ? Icons.broken_image_outlined : (item.info?.hasVideo == false ? Icons.audiotrack_rounded : Icons.movie_outlined),
                color: k.textDisabled,
                size: 28,
              ),
            ),
    );
  }
}

class _DurationBadge extends StatelessWidget {
  const _DurationBadge({required this.duration, this.small = false});
  final Duration duration;
  final bool small;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: small ? 4 : 6, vertical: small ? 1 : 2),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.66), borderRadius: Radii.innerAll),
    child: Text(
      formatClock(duration),
      style: TextStyle(color: Colors.white, fontSize: small ? 10.5 : 11.5, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
    ),
  );
}

/// Round selection indicator over a poster: accent with a check when selected.
class _SelectDot extends StatelessWidget {
  const _SelectDot({required this.selected, this.size = 22});
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? k.accent : Colors.black.withValues(alpha: .35),
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: selected ? Icon(Icons.check_rounded, size: size * .68, color: k.onAccent) : null,
    );
  }
}

/// Poster thumbnail with a duration badge (player playlist, phone list).
class MediaPoster extends StatelessWidget {
  const MediaPoster({super.key, required this.item, this.width = 112, this.height = 63});
  final LibraryItem item;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: Radii.innerAll,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _PosterImage(item: item),
            if (item.info != null) Positioned(right: 4, bottom: 4, child: _DurationBadge(duration: item.info!.duration, small: true)),
          ],
        ),
      ),
    );
  }
}

class _ConvertPanel extends StatelessWidget {
  const _ConvertPanel();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s6, Space.s6, Space.s6, Space.s1),
          child: Text('Compress & convert', style: t.textTheme.titleLarge),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s6, 0, Space.s6, Space.s3),
          child: Text(convertSummary(c.settings.convert), style: t.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.s6, Space.s2, Space.s6, Space.s4),
            child: ConvertOptionsPanel(
              options: c.settings.convert,
              onChanged: (o) => c.updateSettings(c.settings.copyWith(convert: o)),
            ),
          ),
        ),
        Divider(color: k.border),
        // Metadata: where outputs go (a quiet link to Settings).
        InkWell(
          onTap: () => c.go(AppPage.settings),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.s6, Space.s3, Space.s6, Space.s4),
            child: Row(
              children: [
                Icon(Icons.folder_outlined, size: 16, color: k.textSecondary),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: Text('Saves to: ${outputLocationText(c)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                ),
                const SizedBox(width: Space.s2),
                Text(
                  'Change',
                  style: t.textTheme.labelMedium?.copyWith(color: k.textAccent, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Where outputs go, in words (fixed public folders on Android).
String outputLocationText(AppController c) {
  final roots = c.engine?.outputRoots;
  if (roots != null) return 'Movies/Reelsmith (videos) · Pictures/Reelsmith (GIFs & images) · Music/Reelsmith (audio)';
  final out = c.settings.output;
  return switch (out.location) {
    OutputLocation.subfolder => '“${out.subfolderName}” folder next to each video',
    OutputLocation.sameFolder => 'Same folder as each video',
    OutputLocation.custom => out.customFolder ?? 'Custom folder (not set)',
  };
}

/// One-line summary of the current convert options, e.g. `Visually lossless · H.265 · MP4`.
String convertSummary(ConvertOptions o) => [
  o.quality == QualityMode.targetSize ? 'Target ${o.targetSizeMb.toStringAsFixed(o.targetSizeMb % 1 == 0 ? 0 : 1)} MB' : o.quality.label,
  if (o.quality != QualityMode.lossless) o.codec.label.split(' /').first,
  o.container.label,
].join(' · ');

void startConvert(BuildContext context, List<LibraryItem> selected) {
  final c = AppScope.read(context);
  final jobs = c.convert(selected);
  final failed = jobs.where((j) => j.status.isFinished).length;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      persist: false,
      content: Text('${jobs.length - failed} queued${failed > 0 ? ', $failed could not start (see Queue)' : ''}'),
      action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
    ),
  );
}

Future<void> showAddSheet(BuildContext context, {required VoidCallback onAddFiles, required VoidCallback onAddFolder}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (ctx) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Space.s3, 0, Space.s3, Space.s3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const IconDisc(icon: Icons.video_file_outlined, size: 40),
            title: const Text('Videos'),
            subtitle: const Text('Pick one or more videos'),
            onTap: () {
              Navigator.pop(ctx);
              onAddFiles();
            },
          ),
          ListTile(
            leading: const IconDisc(icon: Icons.folder_open_outlined, size: 40, tone: Tone.neutral),
            title: const Text('Folder'),
            subtitle: const Text('Every video in a folder (batch)'),
            onTap: () {
              Navigator.pop(ctx);
              onAddFolder();
            },
          ),
        ],
      ),
    ),
  ),
);

/// Convert options in a draggable bottom sheet (phone layout).
Future<void> showConvertOptionsSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (ctx) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.85,
    minChildSize: 0.4,
    maxChildSize: 0.95,
    builder: (ctx, scroll) {
      final c = AppScope.of(ctx);
      final t = Theme.of(ctx);
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(Space.s5, 0, Space.s5, Space.s6),
        children: [
          Row(
            children: [
              Expanded(child: Text('Compress & convert', style: t.textTheme.headlineSmall)),
              // Always reachable, unlike a button at the end of a long list.
              FilledButton.tonal(key: const ValueKey('optionsDone'), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
            ],
          ),
          const SizedBox(height: Space.s1),
          Text('Saved to ${outputLocationText(c)}', style: t.textTheme.bodySmall),
          const SizedBox(height: Space.s4),
          ConvertOptionsPanel(
            options: c.settings.convert,
            onChanged: (o) => c.updateSettings(c.settings.copyWith(convert: o)),
          ),
        ],
      );
    },
  ),
);

class _CompactLibrary extends StatelessWidget {
  const _CompactLibrary({required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final ready = c.toolStatus == ToolStatus.ready;
    if (c.items.isEmpty) {
      final failed = c.toolStatus == ToolStatus.error;
      return EmptyState(
        icon: failed ? Icons.error_outline_rounded : Icons.video_library_rounded,
        tone: failed ? Tone.error : Tone.accent,
        title: failed ? 'Media engine unavailable' : 'Add videos to start',
        message: failed
            ? c.toolMessage
            : 'Compress without visible quality loss, convert, trim, make GIFs and capture snapshots — one video or a whole folder at a time.',
        action: FilledButton.icon(
          key: const ValueKey('addVideos'),
          onPressed: ready ? onAddFiles : null,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add videos'),
        ),
        secondary: TextButton.icon(
          onPressed: ready ? onAddFolder : null,
          icon: const Icon(Icons.folder_open_outlined, size: 18),
          label: const Text('Add a folder'),
        ),
      );
    }
    final usable = c.items.where((i) => i.usable).toList();
    final selected = c.selectedItems;
    final allSelected = usable.isNotEmpty && selected.length == usable.length;
    final bytes = selected.fold<int>(0, (s, i) => s + (i.info?.sizeBytes ?? 0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s5, Space.s4, Space.s2, Space.s2),
          child: PageHeader(
            title: 'Media',
            subtitle: selected.isEmpty
                ? '${c.items.length} videos · tap to select'
                : '${selected.length} of ${c.items.length} selected · ${formatBytes(bytes)}',
            actions: [
              IconButton(
                tooltip: 'Add videos',
                onPressed: () => showAddSheet(context, onAddFiles: onAddFiles, onAddFolder: onAddFolder),
                icon: const Icon(Icons.add_rounded),
              ),
              IconButton(
                tooltip: allSelected ? 'Deselect all' : 'Select all',
                onPressed: usable.isEmpty ? null : () => c.selectAll(!allSelected),
                icon: Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded),
              ),
              _SelectionMenu(selected: selected),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s3),
            itemCount: c.items.length,
            itemBuilder: (context, i) => _CompactTile(item: c.items[i]),
          ),
        ),
        // Sticky primary action bar (sits above the floating nav, never under it).
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s3, 0, Space.s3, 0),
          child: Material(
            key: const ValueKey('convertBar'),
            color: k.raised,
            shape: RoundedRectangleBorder(
              borderRadius: Radii.panelAll,
              side: BorderSide(color: k.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.s2, Space.s2, Space.s2, Space.s2),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('convertOptions'),
                      borderRadius: Radii.elementAll,
                      onTap: () => showConvertOptionsSheet(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Space.s2),
                        child: Row(
                          children: [
                            Icon(Icons.tune_rounded, size: 20, color: k.textAccent),
                            const SizedBox(width: Space.s2),
                            Expanded(
                              child: Text(convertSummary(c.settings.convert), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                  PressScale(
                    child: FilledButton.icon(
                      key: const ValueKey('convertSelected'),
                      onPressed: selected.isEmpty || !ready ? null : () => startConvert(context, selected),
                      icon: const Icon(Icons.bolt_rounded, size: 18),
                      label: Text(selected.length <= 1 ? 'Convert' : 'Convert ${selected.length}'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactTile extends StatelessWidget {
  const _CompactTile({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final info = item.info;
    final canEdit = item.usable && (info?.hasVideo ?? false);
    final sel = item.selected && item.usable;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2),
      child: PressScale(
        child: Material(
          color: k.card,
          shape: RoundedRectangleBorder(
            borderRadius: Radii.containerAll,
            side: sel ? BorderSide(color: k.accent, width: 1.5) : BorderSide(color: k.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => c.toggleSelected(item),
            onLongPress: canEdit ? () => c.openInEditor(item) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.s2, Space.s2, 0, Space.s2),
              child: Row(
                children: [
                  Stack(
                    children: [
                      MediaPoster(item: item, width: 104, height: 58.5),
                      if (item.usable) Positioned(left: 4, top: 4, child: _SelectDot(selected: item.selected, size: 20)),
                    ],
                  ),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        if (item.probing)
                          Text('Reading media info…', style: t.textTheme.bodySmall)
                        else if (item.error != null)
                          Text(
                            item.error!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.bodySmall?.copyWith(color: k.textError),
                          )
                        else if (info != null)
                          Text(
                            '${mediaSpecs(info)} · ${formatBytes(info.sizeBytes)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Actions',
                    icon: const Icon(Icons.more_vert_rounded),
                    onSelected: (v) {
                      switch (v) {
                        case 'play':
                          c.openInPlayer(item);
                        case 'edit':
                          c.openInEditor(item);
                        case 'convert':
                          startConvert(context, [item]);
                        case 'remove':
                          c.removeItems([item]);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'play',
                        enabled: item.usable,
                        child: const ListTile(leading: Icon(Icons.play_arrow_rounded), title: Text('Play')),
                      ),
                      PopupMenuItem(
                        value: 'edit',
                        enabled: canEdit,
                        child: const ListTile(leading: Icon(Icons.content_cut_rounded), title: Text('Edit · trim · GIF')),
                      ),
                      PopupMenuItem(
                        value: 'convert',
                        enabled: item.usable,
                        child: const ListTile(leading: Icon(Icons.bolt_rounded), title: Text('Convert only this')),
                      ),
                      const PopupMenuItem(
                        value: 'remove',
                        child: ListTile(leading: Icon(Icons.close_rounded), title: Text('Remove from list')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
