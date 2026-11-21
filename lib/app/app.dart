import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/util/path_utils.dart';
import '../features/editor/editor_page.dart';
import '../features/editor/preview_player.dart';
import '../features/library/library_page.dart';
import '../features/player/player_page.dart';
import '../features/queue/queue_page.dart';
import '../features/settings/settings_page.dart';
import '../platform/android/android_engine.dart';
import '../ui/widgets.dart';
import 'app_controller.dart';
import 'theme.dart';

/// Makes the [AppController] (and the preview factory) available to the tree
/// and rebuilds dependents when it notifies.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required this.playerFactory, required super.child}) : super(notifier: controller);

  final PreviewPlayerFactory playerFactory;

  static AppController of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppController read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static PreviewPlayerFactory players(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.playerFactory;
}

/// Lets non-widget code (queue callbacks) show snackbars.
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Lets non-widget code (window close handler) show dialogs.
final navigatorKey = GlobalKey<NavigatorState>();

class ReelsmithApp extends StatelessWidget {
  const ReelsmithApp({super.key, required this.controller, required this.playerFactory});
  final AppController controller;
  final PreviewPlayerFactory playerFactory;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      playerFactory: playerFactory,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MaterialApp(
          title: Brand.name,
          scaffoldMessengerKey: messengerKey,
          navigatorKey: navigatorKey,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: controller.settings.themeMode,
          // Touch type scale (Astryx: base 16 px) at phone widths.
          builder: (context, child) => isCompact(context) ? Theme(data: buildTheme(Theme.of(context).brightness, touch: true), child: child!) : child!,
          home: const HomeShell(),
        ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.page, this.icon, this.selectedIcon, this.label, this.shortcut);
  final AppPage page;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final String shortcut;
}

const _nav = [
  _NavItem(AppPage.library, Icons.video_library_outlined, Icons.video_library_rounded, 'Media', 'Ctrl+1'),
  _NavItem(AppPage.player, Icons.play_circle_outline_rounded, Icons.play_circle_rounded, 'Player', 'Ctrl+2'),
  _NavItem(AppPage.editor, Icons.content_cut_outlined, Icons.content_cut_rounded, 'Editor', 'Ctrl+3'),
  _NavItem(AppPage.queue, Icons.motion_photos_on_outlined, Icons.motion_photos_on_rounded, 'Queue', 'Ctrl+4'),
  _NavItem(AppPage.settings, Icons.settings_outlined, Icons.settings_rounded, 'Settings', 'Ctrl+5'),
];

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  bool _dragging = false;

  /// System picker: SAF document picker on Android, Win32 dialog on Windows.
  Future<List<String>> _pickFiles() async {
    final e = AppScope.read(context).engine;
    if (e is AndroidEngine) return e.pickVideos();
    final res = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: videoExtensions.where((e) => e != 'gif').toList(),
      dialogTitle: 'Add videos',
    );
    return res?.paths.whereType<String>().toList() ?? const [];
  }

  Future<void> _addFiles() async {
    final c = AppScope.read(context);
    final paths = await _pickFiles();
    if (paths.isEmpty) return;
    c.go(AppPage.library);
    await c.addPaths(paths);
  }

  Future<void> _addFolder() async {
    final c = AppScope.read(context);
    final e = c.engine;
    final List<String> paths;
    if (e is AndroidEngine) {
      paths = await e.pickFolder(recursive: c.settings.recursiveScan);
    } else {
      final folder = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Add a folder of videos');
      paths = folder == null ? const [] : [folder];
    }
    if (paths.isEmpty) return;
    c.go(AppPage.library);
    final added = await c.addPaths(paths);
    if (mounted && added == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No new video files found in that folder.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final page = switch (c.page) {
      AppPage.library => LibraryPage(onAddFiles: _addFiles, onAddFolder: _addFolder),
      AppPage.player => PlayerPage(onAddFiles: _addFiles),
      AppPage.editor => const EditorPage(),
      AppPage.queue => const QueuePage(),
      AppPage.settings => const SettingsPage(),
    };
    final body = AnimatedSwitcher(
      duration: Motion.of(context, Motion.fast),
      switchInCurve: Motion.ease,
      child: KeyedSubtree(key: ValueKey(c.page), child: page),
    );
    if (isCompact(context)) return _CompactShell(body: body);

    final k = AppTokens.of(context);
    final scaffold = Scaffold(
      body: Stack(
        children: [
          Row(
            children: [
              // Rebuild on queue progress too (the controller does not forward it).
              ListenableBuilder(
                listenable: c.queue,
                builder: (_, _) => _Sidebar(onAddFiles: _addFiles),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, Space.s2, Space.s2, Space.s2),
                  // Astryx AppShell: the page sits on a raised surface above
                  // the body background. A Material (not a decorated Container)
                  // so ink splashes and ListTile backgrounds stay visible.
                  child: DecoratedBox(
                    decoration: BoxDecoration(borderRadius: Radii.containerAll, boxShadow: k.shadow(Elevation.low)),
                    child: Material(
                      color: k.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: Radii.containerAll,
                        side: BorderSide(color: k.dark ? Colors.white.withValues(alpha: .08) : k.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: body,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_dragging) const _DropOverlay(),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _addFiles,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true, shift: true): _addFolder,
        for (var i = 0; i < _nav.length; i++) SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), control: true): () => c.go(_nav[i].page),
      },
      child: Focus(
        autofocus: true,
        child: !Platform.isWindows
            ? scaffold
            : DropTarget(
                onDragEntered: (_) => setState(() => _dragging = true),
                onDragExited: (_) => setState(() => _dragging = false),
                onDragDone: (d) async {
                  setState(() => _dragging = false);
                  final paths = d.files.map((f) => f.path).toList();
                  c.go(AppPage.library);
                  final added = await c.addPaths(paths);
                  if (context.mounted && added == 0) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('Nothing new to add — only video files and folders are accepted.')));
                  }
                },
                child: scaffold,
              ),
      ),
    );
  }
}

/// Phone layout: full-bleed page, a live progress strip while the queue is
/// busy, and a Material 3 navigation bar with badges.
class _CompactShell extends StatelessWidget {
  const _CompactShell({required this.body});
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: t.brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: t.colorScheme.surface,
        body: SafeArea(bottom: false, child: body),
        bottomNavigationBar: ListenableBuilder(
          listenable: c.queue,
          builder: (context, _) {
            final stats = c.queue.stats;
            final active = c.queue.jobs.where((j) => j.status.isActive).length;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stats.total > 0 && stats.isBusy && c.page != AppPage.queue)
                  Material(
                    key: const ValueKey('miniProgress'),
                    color: AppTokens.of(context).muted,
                    child: InkWell(
                      onTap: () => c.go(AppPage.queue),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        child: PercentBar(value: stats.overall, label: 'Processing · ${stats.finished}/${stats.total} done', height: 4),
                      ),
                    ),
                  ),
                Divider(height: 1, color: AppTokens.of(context).border),
                NavigationBar(
                  selectedIndex: _nav.indexWhere((n) => n.page == c.page),
                  onDestinationSelected: (i) => c.go(_nav[i].page),
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: [
                    for (final n in _nav)
                      NavigationDestination(
                        icon: Badge(
                          isLabelVisible: (n.page == AppPage.queue && active > 0) || (n.page == AppPage.library && c.items.isNotEmpty),
                          label: Text(n.page == AppPage.queue ? '$active' : '${c.items.length}'),
                          child: Icon(n.icon),
                        ),
                        selectedIcon: Icon(n.selectedIcon),
                        label: n.label,
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Astryx SideNav: brand header, primary action, nav items with a quiet
/// selected fill, queue progress and engine status at the bottom.
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.onAddFiles});
  final VoidCallback onAddFiles;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final stats = c.queue.stats;
    final running = c.queue.jobs.where((j) => j.status.isActive).length;
    return SizedBox(
      width: 236,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.s3, Space.s5, Space.s3, Space.s3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s1),
              child: Row(
                children: [
                  const BrandMark(size: 32),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(Brand.name, style: t.textTheme.titleMedium),
                        Text('Video toolkit', style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s5),
            FilledButton.icon(
              onPressed: c.toolStatus == ToolStatus.ready ? onAddFiles : null,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('Add videos'),
            ),
            const SizedBox(height: Space.s5),
            Padding(
              padding: const EdgeInsets.only(left: Space.s3, bottom: Space.s2),
              child: Text('WORKSPACE', style: t.textTheme.labelSmall?.copyWith(color: k.textDisabled)),
            ),
            for (final n in _nav)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: _NavTile(
                  item: n,
                  selected: c.page == n.page,
                  badge: n.page == AppPage.queue && running > 0 ? '$running' : (n.page == AppPage.library && c.items.isNotEmpty ? '${c.items.length}' : null),
                  onTap: () => c.go(n.page),
                ),
              ),
            const Spacer(),
            if (stats.total > 0 && stats.isBusy) ...[
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: Radii.containerAll,
                  onTap: () => c.go(AppPage.queue),
                  child: Surface(
                    elevation: Elevation.low,
                    padding: const EdgeInsets.all(Space.s3),
                    color: k.surface,
                    child: PercentBar(value: stats.overall, label: '${stats.finished}/${stats.total} jobs', height: 5),
                  ),
                ),
              ),
              const SizedBox(height: Space.s3),
            ],
            _ToolStatusLine(controller: c),
          ],
        ),
      ),
    );
  }
}

class _NavTile extends StatefulWidget {
  const _NavTile({required this.item, required this.selected, required this.onTap, this.badge});
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final sel = widget.selected;
    return Tooltip(
      message: widget.item.shortcut,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.fast),
            curve: Motion.ease,
            height: ControlSize.md + 2,
            padding: const EdgeInsets.symmetric(horizontal: Space.s3),
            decoration: BoxDecoration(
              color: sel ? (k.dark ? Neutral.n25 : Neutral.n100) : (_hover ? k.overlayHover : Colors.transparent),
              borderRadius: Radii.elementAll,
              boxShadow: sel && !k.dark ? k.shadow(Elevation.low) : null,
              border: sel && k.dark ? Border.all(color: Colors.white.withValues(alpha: .08)) : null,
            ),
            child: Row(
              children: [
                Icon(sel ? widget.item.selectedIcon : widget.item.icon, size: 20, color: sel ? k.textPrimary : k.textSecondary),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Text(
                    widget.item.label,
                    style: t.textTheme.bodyMedium?.copyWith(fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: sel ? k.textPrimary : k.textSecondary),
                  ),
                ),
                if (widget.badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(color: sel ? k.accent : k.accentMuted, borderRadius: Radii.pill),
                    child: Text(
                      widget.badge!,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: sel ? k.onAccent : k.textPrimary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolStatusLine extends StatelessWidget {
  const _ToolStatusLine({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tone = switch (controller.toolStatus) {
      ToolStatus.ready => Tone.success,
      ToolStatus.initializing => Tone.warning,
      ToolStatus.error => Tone.error,
    };
    final hw = (controller.engine?.anyHardware ?? false) && controller.caps.backendChoice;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s1),
      child: Row(
        children: [
          StatusDot(tone: tone),
          const SizedBox(width: Space.s2),
          Expanded(
            child: Text(
              controller.toolStatus == ToolStatus.ready ? '${controller.toolMessage}${hw ? ' · GPU' : ''}' : controller.toolMessage,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _DropOverlay extends StatelessWidget {
  const _DropOverlay();
  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: k.body.withValues(alpha: 0.88),
          padding: const EdgeInsets.all(Space.s6),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: k.focusRing, width: 2),
              borderRadius: Radii.pageAll,
              color: k.infoMuted.withValues(alpha: .25),
            ),
            child: const EmptyState(icon: Icons.file_download_rounded, title: 'Drop to add', message: 'Video files and folders are added to your media list.'),
          ),
        ),
      ),
    );
  }
}
