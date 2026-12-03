import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../core/jobs/job.dart';
import 'tokens.dart';

export 'tokens.dart';

/// Rounded app mark used in the sidebar header and About dialog.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.26),
      child: Image.asset(
        'assets/branding/reelsmith_icon.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(gradient: Brand.gradient),
          child: Icon(Icons.movie_creation_rounded, color: Colors.white, size: size * 0.6),
        ),
      ),
    );
  }
}

/// Layered tonal surface: card background, role radius, 1 px hairline and an
/// optional elevation (soft drop shadow; hairline ring in dark mode). Use
/// elevation only for floating things.
class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.elevation = Elevation.none,
    this.radius = Radii.containerAll,
    this.padding,
    this.color,
    this.border = true,
    this.clip = false,
  });
  final Widget child;
  final Elevation elevation;
  final BorderRadius radius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final bool border;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final ring = k.ring(elevation);
    return Container(
      padding: padding,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: color ?? k.card,
        borderRadius: radius,
        border: ring ?? (border ? Border.all(color: k.border) : null),
        boxShadow: k.shadow(elevation),
      ),
      child: child,
    );
  }
}

/// Small, medium-weight muted label that names a group of content
/// ("Quality", "Up next"). Sentence case, no small caps.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final label = Text(
      text,
      style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary, fontWeight: FontWeight.w600),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (trailing == null) return label;
    return Row(
      children: [
        Expanded(child: label),
        trailing!,
      ],
    );
  }
}

/// Titled card section: a hairline card with an optional icon + title row.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.title, this.icon, this.trailing, required this.child, this.padding = const EdgeInsets.all(Space.s4)});
  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  if (icon != null) ...[IconDisc(icon: icon!, size: 30, tone: Tone.neutral), const SizedBox(width: Space.s3)],
                  Expanded(
                    child: Text(title!, style: t.textTheme.titleMedium?.copyWith(color: k.textPrimary)),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: Space.s4),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// Rounded tinted tile behind an icon (empty states, job kinds, cards).
class IconDisc extends StatelessWidget {
  const IconDisc({super.key, required this.icon, this.size = 40, this.tone = Tone.accent, this.circle = false});
  final IconData icon;
  final double size;
  final Tone tone;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final (fill, fg) = k.tone(tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(size * .3),
      ),
      child: Icon(icon, size: size * .5, color: fg),
    );
  }
}

/// Page header in hierarchy order: optional leading (back), page title
/// (display type) + one-line context, then actions — secondary actions first,
/// the single primary action last (rightmost).
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.leading, this.titleKey});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: Space.s2)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, key: titleKey, style: t.textTheme.headlineLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtitle != null) ...[
                const SizedBox(height: Space.s1),
                Text(
                  subtitle!,
                  style: t.textTheme.bodyMedium?.copyWith(color: k.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        for (final a in actions) ...[const SizedBox(width: Space.s2), a],
      ],
    );
  }
}

/// Press feedback: scales the child to [Motion.pressScale] while a pointer
/// is down. A [Listener], so it never joins the gesture arena (no delay).
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(scale: _down ? Motion.pressScale : 1, duration: Motion.of(context, Motion.fast), curve: Motion.ease, child: widget.child),
    );
  }
}

/// The one entrance per page: fade + [Motion.entranceRise] px rise, played
/// once when the page is mounted. Reduce-motion → shown immediately.
class PageEntrance extends StatelessWidget {
  const PageEntrance({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.entrance);
    if (d == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: d,
      curve: Motion.ease,
      child: child,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * Motion.entranceRise), child: child),
      ),
    );
  }
}

/// One tab of [ToolTabs].
class ToolTab {
  const ToolTab({required this.icon, required this.label, this.key});
  final IconData icon;
  final String label;
  final Key? key;
}

/// Segmented tool tabs (icon + label) on a muted track with a raised
/// selected segment. Scrolls horizontally when the tabs do not fit, so six or
/// more tabs work in a 330 px panel and on a phone. Needs a [TabController]
/// (or a [DefaultTabController] above).
class ToolTabs extends StatelessWidget {
  const ToolTabs({super.key, required this.tabs, this.controller});
  final List<ToolTab> tabs;
  final TabController? controller;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final t = Theme.of(context);
    return Container(
      height: ControlSize.lg + 12,
      padding: const EdgeInsets.all(Space.s1),
      decoration: BoxDecoration(
        color: k.body,
        borderRadius: Radii.containerAll,
        border: Border.all(color: k.border),
      ),
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: EdgeInsets.zero,
        labelPadding: const EdgeInsets.symmetric(horizontal: Space.s3),
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: k.raised,
          borderRadius: Radii.elementAll,
          border: Border.all(color: k.dark ? Colors.white.withValues(alpha: .08) : k.border),
          boxShadow: k.dark ? null : k.shadow(Elevation.low),
        ),
        labelColor: k.textPrimary,
        unselectedLabelColor: k.textSecondary,
        labelStyle: t.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: t.textTheme.labelMedium,
        tabs: [
          for (final tab in tabs)
            Tab(
              key: tab.key,
              height: ControlSize.lg + 4,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(tab.icon, size: 18),
                  const SizedBox(height: 2),
                  Text(tab.label, maxLines: 1, softWrap: false, overflow: TextOverflow.fade),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Label above a control.
class Field extends StatelessWidget {
  const Field({super.key, required this.label, required this.child, this.help});
  final String label;
  final String? help;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary)),
        const SizedBox(height: 6),
        child,
        if (help != null) ...[const SizedBox(height: Space.s1), Text(help!, style: t.textTheme.bodySmall)],
      ],
    );
  }
}

/// Compact dropdown bound to an enum-like list.
class Choice<T> extends StatelessWidget {
  const Choice({super.key, required this.value, required this.items, required this.label, required this.onChanged, this.enabled});
  final T value;
  final List<T> items;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;
  final bool Function(T)? enabled;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return DropdownButtonFormField<T>(
      key: ValueKey(value),
      initialValue: items.contains(value) ? value : null,
      isExpanded: true,
      isDense: true,
      icon: Icon(Icons.unfold_more_rounded, size: 18, color: k.textSecondary),
      dropdownColor: k.raised,
      style: Theme.of(context).textTheme.bodyMedium,
      borderRadius: Radii.containerAll,
      items: [
        for (final i in items)
          DropdownMenuItem<T>(
            value: i,
            enabled: enabled?.call(i) ?? true,
            child: Text(
              label(i),
              overflow: TextOverflow.ellipsis,
              style: (enabled?.call(i) ?? true) ? null : TextStyle(color: k.textDisabled),
            ),
          ),
      ],
      onChanged: onChanged == null ? null : (v) => v == null ? null : onChanged!(v),
    );
  }
}

/// Badge: muted tone fill + tone text, pill shape.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, this.tone = Tone.neutral, this.icon, this.color});
  final String label;
  final Tone tone;
  final IconData? icon;

  /// Overrides the tone's text colour (fill derives from it).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    var (fill, fg) = k.tone(tone);
    if (color != null) {
      fg = color!;
      fill = color!.withValues(alpha: .14);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: 3),
      decoration: BoxDecoration(color: fill, borderRadius: Radii.pill),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: Space.s1)],
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg, height: 1.2, fontFeatures: tabular),
          ),
        ],
      ),
    );
  }
}

/// Small coloured status dot.
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.tone, this.size = 8});
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final c = switch (tone) {
      Tone.neutral => k.textDisabled,
      Tone.accent => k.accent,
      Tone.info => k.info,
      Tone.success => k.success,
      Tone.warning => k.warning,
      Tone.error => k.error,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: c.withValues(alpha: .35), blurRadius: size * .75)],
      ),
    );
  }
}

/// Keyboard shortcut hint.
class Kbd extends StatelessWidget {
  const Kbd(this.keys, {super.key});
  final String keys;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: k.muted,
        borderRadius: Radii.innerAll,
        border: Border(
          top: BorderSide(color: k.borderEmphasized),
          left: BorderSide(color: k.borderEmphasized),
          right: BorderSide(color: k.borderEmphasized),
          bottom: BorderSide(color: k.borderEmphasized, width: 2),
        ),
      ),
      child: Text(
        keys,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: k.textSecondary, height: 1.3),
      ),
    );
  }
}

Widget jobStatusChip(Job job) => switch (job.status) {
  JobStatus.queued => const StatusChip(label: 'Queued', icon: Icons.schedule_rounded),
  JobStatus.running => StatusChip(label: '${(job.progress * 100).toStringAsFixed(job.progress < 0.1 ? 1 : 0)}%', tone: Tone.accent, icon: Icons.sync_rounded),
  JobStatus.done => const StatusChip(label: 'Done', tone: Tone.success, icon: Icons.check_circle_rounded),
  JobStatus.failed => const StatusChip(label: 'Failed', tone: Tone.error, icon: Icons.error_rounded),
  JobStatus.cancelled => const StatusChip(label: 'Cancelled', tone: Tone.warning, icon: Icons.cancel_rounded),
  JobStatus.skipped => const StatusChip(label: 'Skipped', icon: Icons.redo_rounded),
};

/// Empty state: tinted icon disc, a one-sentence title, a supporting line
/// and (at most) one primary action plus an optional quiet secondary.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action, this.secondary, this.tone = Tone.accent});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  final Widget? secondary;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s6, vertical: Space.s4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(Space.s3),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: k.tone(tone).$1.withValues(alpha: .45)),
                  child: IconDisc(icon: icon, size: 64, tone: tone, circle: true),
                ),
                const SizedBox(height: Space.s5),
                Text(title, style: t.textTheme.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: Space.s2),
                Text(
                  message,
                  style: t.textTheme.bodyMedium?.copyWith(color: k.textSecondary),
                  textAlign: TextAlign.center,
                ),
                if (action != null) ...[const SizedBox(height: Space.s6), PressScale(child: action!)],
                if (secondary != null) ...[const SizedBox(height: Space.s2), secondary!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Labeled percentage bar for per-job and overall progress.
class PercentBar extends StatelessWidget {
  const PercentBar({super.key, required this.value, this.label, this.trailing, this.height = 6, this.color});
  final double value;
  final String? label;
  final String? trailing;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final pct = (value.clamp(0, 1) * 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null || trailing != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                if (label != null)
                  Expanded(
                    child: Text(label!, style: t.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                  ),
                Text(
                  trailing ?? '${pct.toStringAsFixed(1)}%',
                  style: t.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: k.textPrimary, fontFeatures: tabular),
                ),
              ],
            ),
          ),
        ClipRRect(
          borderRadius: Radii.pill,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0, 1).toDouble()),
            duration: Motion.of(context, Motion.medium),
            curve: Motion.ease,
            builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: height, color: color ?? k.accent),
          ),
        ),
      ],
    );
  }
}

String pct(double v) => '${(v.clamp(0, 1) * 100).toStringAsFixed(1)}%';

/// Phone / narrow-window layout breakpoint (Material "compact" + "medium").
bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < 720;
