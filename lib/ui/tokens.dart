import 'package:flutter/material.dart';

/// Reelsmith design tokens — built on the open-source **Astryx** design
/// system (github.com/meta/astryx, MIT) *Neutral* foundation (neutral ramp,
/// role radii, quiet elevation, deceleration motion), refreshed in 2026 with
/// one confident warm **ember** accent taken from the brand gradient.
///
/// Rules:
/// * Colour: one accent (ember) for the single primary action per page or
///   group, selection rings, the active nav indicator and progress; status
///   colours only for status. Foreground and background are one decision.
/// * Surfaces are layered tones: canvas ([AppTokens.body]) → page surface
///   ([AppTokens.surface]) → raised cards ([AppTokens.raised]); 1 px hairline
///   borders; shadows only on floating things (nav pill, sheets, menus,
///   player controls).
/// * Shape: radius follows role — inner 6, element 10, container 14,
///   panel 20, page 28, pill; nested corners stay concentric.
/// * Motion carries meaning; small feedback is faster than big entrances;
///   controlled deceleration, no bounce, nothing loops; every animation has a
///   reduced form ([Motion.of]).
/// * Type: base 14 px (desktop) / 16 px (touch); page titles 30 / 26 px,
///   weight 700, tracking −0.5; tabular figures everywhere.
///
/// Features must take colours, radii, spacing, durations and shadows from
/// here (or the [ThemeData] built from it) — never raw `Color(0x…)`.

/// Neutral ramp (stop → hex); dark mode picks the mirrored stop.
abstract final class Neutral {
  static const n0 = Color(0xFF000000);
  static const n5 = Color(0xFF111111);
  static const n8 = Color(0xFF161616);
  static const n10 = Color(0xFF1B1B1B);
  static const n12 = Color(0xFF202020);
  static const n15 = Color(0xFF262626);
  static const n20 = Color(0xFF303030);
  static const n25 = Color(0xFF3B3B3B);
  static const n30 = Color(0xFF474747);
  static const n35 = Color(0xFF525252);
  static const n40 = Color(0xFF5E5E5E);
  static const n50 = Color(0xFF777777);
  static const n60 = Color(0xFF919191);
  static const n65 = Color(0xFF9E9E9E);
  static const n70 = Color(0xFFABABAB);
  static const n80 = Color(0xFFC6C6C6);
  static const n85 = Color(0xFFD4D4D4);
  static const n90 = Color(0xFFE2E2E2);
  static const n93 = Color(0xFFEDECEA);
  static const n95 = Color(0xFFF4F3F1);
  static const n97 = Color(0xFFF9F8F7);
  static const n100 = Color(0xFFFFFFFF);
}

/// Ember accent ramp (from the brand gradient's ember stop #FF6A3D).
abstract final class Ember {
  /// Light-mode accent: white text on it is ≥ 4.5:1.
  static const e600 = Color(0xFFC63F1A);
  static const e700 = Color(0xFFA93413);

  /// Brand stop (app mark only; too light for white text).
  static const e500 = Color(0xFFFF6A3D);

  /// Dark-mode accent: near-black text on it is ≥ 4.5:1.
  static const e400 = Color(0xFFFF7D55);
  static const e300 = Color(0xFFFFA285);
  static const e100 = Color(0xFFFDE8E0);
  static const e50 = Color(0xFFFEF3EF);
  static const e900 = Color(0xFF3A1D14);
}

/// Shape roles.
abstract final class Radii {
  static const double inner = 6;
  static const double element = 10;
  static const double container = 14;
  static const double panel = 20;
  static const double page = 28;
  static const double full = 9999;

  static const innerAll = BorderRadius.all(Radius.circular(inner));
  static const elementAll = BorderRadius.all(Radius.circular(element));
  static const containerAll = BorderRadius.all(Radius.circular(container));
  static const panelAll = BorderRadius.all(Radius.circular(panel));
  static const pageAll = BorderRadius.all(Radius.circular(page));
  static const pill = BorderRadius.all(Radius.circular(full));
}

/// 4 px spacing scale (`--spacing-1` … ; `--spacing-4` = 16 px).
abstract final class Space {
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;
  static const double s8 = 32;
  static const double s10 = 40;
  static const double s12 = 48;
}

/// Motion (fast 125, medium 300, slow 700 ms) with deceleration.
abstract final class Motion {
  static const fast = Duration(milliseconds: 125);
  static const medium = Duration(milliseconds: 300);
  static const slow = Duration(milliseconds: 700);

  /// Page entrance: fade + [entranceRise] px rise, once per page.
  static const entrance = Duration(milliseconds: 260);
  static const double entranceRise = 8;

  /// Press feedback scale for buttons, cards and nav items.
  static const double pressScale = 0.98;

  /// Hover lift for cards (px) and poster zoom inside its frame.
  static const double hoverLift = 2;
  static const double posterZoom = 1.03;

  static const ease = Curves.easeOutCubic; // controlled deceleration, no bounce
  static const emphasized = Curves.easeOutQuart;

  /// Hover-reveal guards (show after [hoverDelay], hide after [hideDelay]).
  static const hoverDelay = Duration(milliseconds: 400);
  static const hideDelay = Duration(milliseconds: 2500);

  /// Respects the platform's reduce-motion setting.
  static Duration of(BuildContext context, Duration d) => reduced(context) ? Duration.zero : d;

  /// True when the platform asks for reduced motion.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) == true;
}

/// Control heights: visual size differs from target size on touch; mixed
/// controls in one row share the height.
abstract final class ControlSize {
  static const double sm = 32;
  static const double md = 36;
  static const double lg = 44;
  static const double touchTarget = 48;
}

enum Elevation { none, low, med, high }

/// Semantic colour roles + shadows for one brightness.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.dark,
    required this.body,
    required this.surface,
    required this.card,
    required this.raised,
    required this.muted,
    required this.inverted,
    required this.accent,
    required this.onAccent,
    required this.accentHover,
    required this.accentTint,
    required this.textAccent,
    required this.accentMuted,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDisabled,
    required this.border,
    required this.borderEmphasized,
    required this.skeleton,
    required this.overlay,
    required this.overlayHover,
    required this.overlayPressed,
    required this.focusRing,
    required this.info,
    required this.success,
    required this.warning,
    required this.error,
    required this.onStatus,
    required this.textInfo,
    required this.textSuccess,
    required this.textWarning,
    required this.textError,
    required this.infoMuted,
    required this.successMuted,
    required this.warningMuted,
    required this.errorMuted,
  });

  final bool dark;

  /// Canvas (window background) → page surface → cards → raised (floating).
  final Color body, surface, card, raised, muted, inverted;

  /// Ember accent: fill for the one primary action, [onAccent] text on it,
  /// [accentHover] its hover fill, [accentTint] a soft tint (selected nav,
  /// empty-state disc), [textAccent] accent-coloured text/icons on surfaces.
  final Color accent, onAccent, accentHover, accentTint, textAccent;

  /// Neutral muted fill (tracks, neutral badges, disabled fills).
  final Color accentMuted;
  final Color textPrimary, textSecondary, textDisabled;
  final Color border, borderEmphasized, skeleton;

  /// [focusRing] = selection and keyboard focus ring (the accent).
  final Color overlay, overlayHover, overlayPressed, focusRing;
  final Color info, success, warning, error, onStatus;
  final Color textInfo, textSuccess, textWarning, textError;
  final Color infoMuted, successMuted, warningMuted, errorMuted;

  static const light = AppTokens(
    dark: false,
    body: Neutral.n95,
    surface: Neutral.n100,
    card: Neutral.n100,
    raised: Neutral.n100,
    muted: Neutral.n97,
    inverted: Neutral.n10,
    accent: Ember.e600,
    onAccent: Neutral.n100,
    accentHover: Ember.e700,
    accentTint: Ember.e100,
    textAccent: Ember.e700,
    accentMuted: Neutral.n90,
    textPrimary: Neutral.n10,
    textSecondary: Neutral.n40,
    textDisabled: Neutral.n60,
    border: Color(0x14000000),
    borderEmphasized: Neutral.n85,
    skeleton: Neutral.n90,
    overlay: Color(0x80000000),
    overlayHover: Color(0x0A000000),
    overlayPressed: Color(0x14000000),
    focusRing: Ember.e600,
    info: Color(0xFF0074E2),
    success: Color(0xFF198100),
    warning: Color(0xFFFFCE2F),
    error: Color(0xFFC9303A),
    onStatus: Neutral.n100,
    textInfo: Color(0xFF0067CE),
    textSuccess: Color(0xFF2F7D33),
    textWarning: Color(0xFF7A6000),
    textError: Color(0xFFC0262C),
    infoMuted: Color(0xFFDCEBFF),
    successMuted: Color(0xFFDDF0DA),
    warningMuted: Color(0xFFF8EBC4),
    errorMuted: Color(0xFFFFDDD9),
  );

  static const darkTokens = AppTokens(
    dark: true,
    body: Neutral.n8,
    surface: Neutral.n10,
    card: Neutral.n12,
    raised: Neutral.n15,
    muted: Neutral.n15,
    inverted: Neutral.n95,
    accent: Ember.e400,
    onAccent: Neutral.n5,
    accentHover: Ember.e300,
    accentTint: Ember.e900,
    textAccent: Ember.e300,
    accentMuted: Neutral.n25,
    textPrimary: Neutral.n95,
    textSecondary: Neutral.n70,
    textDisabled: Neutral.n40,
    border: Color(0x17FFFFFF),
    borderEmphasized: Neutral.n30,
    skeleton: Neutral.n25,
    overlay: Color(0xCC000000),
    overlayHover: Color(0x0FFFFFFF),
    overlayPressed: Color(0x1AFFFFFF),
    focusRing: Ember.e400,
    info: Color(0xFF6D9CFE),
    success: Color(0xFF64AF4C),
    warning: Color(0xFFFFCE2F),
    error: Color(0xFFFF705D),
    onStatus: Neutral.n5,
    textInfo: Color(0xFFA1CAFF),
    textSuccess: Color(0xFF90CA90),
    textWarning: Color(0xFFE3C36C),
    textError: Color(0xFFFFAEA7),
    infoMuted: Color(0x3D88BCFF),
    successMuted: Color(0x3D90CA90),
    warningMuted: Color(0x3DE3C36C),
    errorMuted: Color(0x3DFFAEA7),
  );

  static AppTokens of(BuildContext context) => Theme.of(context).extension<AppTokens>() ?? light;

  /// Soft two-drop shadows for floating things; in dark mode a faint inner
  /// white ring ([ring]) keeps edges readable.
  List<BoxShadow> shadow(Elevation e) {
    BoxShadow drop(double y, double blur, double lightA, double darkA) => BoxShadow(
      offset: Offset(0, y),
      blurRadius: blur,
      color: Colors.black.withValues(alpha: dark ? darkA : lightA),
    );
    return switch (e) {
      Elevation.none => const [],
      Elevation.low => [drop(1, 2, .04, .25), drop(4, 12, .06, .35)],
      Elevation.med => [drop(2, 6, .06, .35), drop(10, 28, .10, .50)],
      Elevation.high => [drop(4, 10, .08, .50), drop(18, 44, .16, .70)],
    };
  }

  /// Dark-mode hairline that pairs with [shadow] (none in light mode).
  Border? ring(Elevation e) => !dark || e == Elevation.none
      ? null
      : Border.all(
          color: Colors.white.withValues(
            alpha: switch (e) {
              Elevation.low => .07,
              Elevation.med => .10,
              _ => .13,
            },
          ),
        );

  /// (fill, text) pair for a status/tone badge.
  (Color, Color) tone(Tone t) => switch (t) {
    Tone.neutral => (accentMuted.withValues(alpha: dark ? 1 : .7), textSecondary),
    Tone.accent => (accentTint, textAccent),
    Tone.info => (infoMuted, textInfo),
    Tone.success => (successMuted, textSuccess),
    Tone.warning => (warningMuted, textWarning),
    Tone.error => (errorMuted, textError),
  };

  @override
  AppTokens copyWith() => this;

  @override
  AppTokens lerp(AppTokens? other, double t) => (other == null || t < .5) ? this : other;
}

enum Tone { neutral, accent, info, success, warning, error }
