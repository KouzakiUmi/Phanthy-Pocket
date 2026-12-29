import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Five curated low-saturation palettes inspired by dsh-Go and cccodroid.
enum PocketPalette {
  jade('jade', '青瓷', '默认 · 清润', Color(0xFF0A7866), Color(0xFF73DFC2)),
  mist('mist', '雾蓝', 'DSH · 雾蓝', Color(0xFF3E5CE0), Color(0xFF8AA4FF)),
  native('native', '陶土', '暖纸 · 陶土', Color(0xFFB64E2D), Color(0xFFE4896B)),
  dusk('dusk', '暮紫', 'DSH · 暮紫', Color(0xFF6B529E), Color(0xFFBCA5EB)),
  zhuyue('zhuyue', '逐月', '极简 · 素灰', Color(0xFF2B303A), Color(0xFFD4DAE5));

  const PocketPalette(
    this.id,
    this.label,
    this.tagline,
    this.swatchLight,
    this.swatchDark,
  );

  final String id;
  final String label;
  final String tagline;
  final Color swatchLight;
  final Color swatchDark;

  static PocketPalette fromName(String? name) {
    for (final p in values) {
      if (p.id == name) return p;
    }
    return PocketPalette.jade;
  }
}

@immutable
class PocketTokens extends ThemeExtension<PocketTokens> {
  const PocketTokens({
    required this.paper,
    required this.surface,
    required this.surfaceElevated,
    required this.panel,
    required this.panelDetail,
    required this.ink,
    required this.inkMuted,
    required this.hairline,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.onPrimarySoft,
    required this.userBubble,
    required this.userBubbleBorder,
    required this.codeBg,
    required this.codeHeaderBg,
    required this.codeBorder,
    required this.thinkingBg,
    required this.thinkingAccent,
    required this.composerBg,
    required this.composerBorder,
    required this.statusOk,
    required this.statusWarn,
    required this.statusErr,
    required this.statusBusy,
  });

  final Color paper;
  final Color surface;
  final Color surfaceElevated;
  final Color panel;
  final Color panelDetail;
  final Color ink;
  final Color inkMuted;
  final Color hairline;
  final Color primary;
  final Color onPrimary;
  final Color primarySoft;
  final Color onPrimarySoft;
  final Color userBubble;
  final Color userBubbleBorder;
  final Color codeBg;
  final Color codeHeaderBg;
  final Color codeBorder;
  final Color thinkingBg;
  final Color thinkingAccent;
  final Color composerBg;
  final Color composerBorder;
  final Color statusOk;
  final Color statusWarn;
  final Color statusErr;
  final Color statusBusy;

  static PocketTokens of(PocketPalette palette, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch ((palette, dark)) {
      (PocketPalette.jade, false) => const PocketTokens(
        paper: Color(0xFFF3F7F6),
        surface: Color(0xFFFFFFFF),
        surfaceElevated: Color(0xFFEAF2F0),
        panel: Color(0xFFDFF3EC),
        panelDetail: Color(0xFF3E5A5C),
        ink: Color(0xFF152427),
        inkMuted: Color(0xFF4F6469),
        hairline: Color(0xFFD6E2E0),
        primary: Color(0xFF0A7866),
        onPrimary: Color(0xFFFFFFFF),
        primarySoft: Color(0xFFD8F2EA),
        onPrimarySoft: Color(0xFF064D41),
        userBubble: Color(0xFFD9F2EA),
        userBubbleBorder: Color(0xFFC1E5DA),
        codeBg: Color(0xFFF6F9F8),
        codeHeaderBg: Color(0xFFECF2F0),
        codeBorder: Color(0xFFD6E2E0),
        thinkingBg: Color(0xFFF0F5F4),
        thinkingAccent: Color(0xFF5D8387),
        composerBg: Color(0xFFFFFFFF),
        composerBorder: Color(0xFFC9D9D6),
        statusOk: Color(0xFF0E7A56),
        statusWarn: Color(0xFF9A6400),
        statusErr: Color(0xFFA8322E),
        statusBusy: Color(0xFF0A7866),
      ),
      (PocketPalette.jade, true) => const PocketTokens(
        paper: Color(0xFF131B20),
        surface: Color(0xFF1A242B),
        surfaceElevated: Color(0xFF212E36),
        panel: Color(0xFF183135),
        panelDetail: Color(0xFFB5CDD6),
        ink: Color(0xFFE4ECEF),
        inkMuted: Color(0xFF9BAEB8),
        hairline: Color(0xFF2C3B44),
        primary: Color(0xFF73DFC2),
        onPrimary: Color(0xFF07342B),
        primarySoft: Color(0xFF1A3A36),
        onPrimarySoft: Color(0xFFB6F2E1),
        userBubble: Color(0xFF193D38),
        userBubbleBorder: Color(0xFF26554E),
        codeBg: Color(0xFF11181C),
        codeHeaderBg: Color(0xFF172127),
        codeBorder: Color(0xFF2A3942),
        thinkingBg: Color(0xFF172229),
        thinkingAccent: Color(0xFF6DA6AA),
        composerBg: Color(0xFF1A242B),
        composerBorder: Color(0xFF334550),
        statusOk: Color(0xFF6ADBA8),
        statusWarn: Color(0xFFF0BE6A),
        statusErr: Color(0xFFFFA8A0),
        statusBusy: Color(0xFF73DFC2),
      ),
      (PocketPalette.mist, false) => const PocketTokens(
        paper: Color(0xFFEFF4FC),
        surface: Color(0xFFFAFCFF),
        surfaceElevated: Color(0xFFE6ECF7),
        panel: Color(0xFFE3ECFD),
        panelDetail: Color(0xFF43506B),
        ink: Color(0xFF1E232E),
        inkMuted: Color(0xFF545D6E),
        hairline: Color(0xFFD7DFEC),
        primary: Color(0xFF3E5CE0),
        onPrimary: Color(0xFFFFFFFF),
        primarySoft: Color(0xFFE0E8FC),
        onPrimarySoft: Color(0xFF1D3185),
        userBubble: Color(0xFFE2EAFB),
        userBubbleBorder: Color(0xFFCBD9F7),
        codeBg: Color(0xFFF3F6FC),
        codeHeaderBg: Color(0xFFE7EDF8),
        codeBorder: Color(0xFFD5DDEC),
        thinkingBg: Color(0xFFECEFF8),
        thinkingAccent: Color(0xFF6B578F),
        composerBg: Color(0xFFFAFCFF),
        composerBorder: Color(0xFFCBD5E6),
        statusOk: Color(0xFF1D7A4E),
        statusWarn: Color(0xFF9A6400),
        statusErr: Color(0xFFB33632),
        statusBusy: Color(0xFF3E5CE0),
      ),
      (PocketPalette.mist, true) => const PocketTokens(
        paper: Color(0xFF191D26),
        surface: Color(0xFF212631),
        surfaceElevated: Color(0xFF292F3C),
        panel: Color(0xFF232D44),
        panelDetail: Color(0xFFB8C2D8),
        ink: Color(0xFFE6E9F0),
        inkMuted: Color(0xFFA3AAB8),
        hairline: Color(0xFF323845),
        primary: Color(0xFF8AA4FF),
        onPrimary: Color(0xFF121F4A),
        primarySoft: Color(0xFF263354),
        onPrimarySoft: Color(0xFFD2DDFD),
        userBubble: Color(0xFF24314D),
        userBubbleBorder: Color(0xFF344568),
        codeBg: Color(0xFF151921),
        codeHeaderBg: Color(0xFF1D222D),
        codeBorder: Color(0xFF303644),
        thinkingBg: Color(0xFF1F2330),
        thinkingAccent: Color(0xFFA99AD0),
        composerBg: Color(0xFF212631),
        composerBorder: Color(0xFF3A4152),
        statusOk: Color(0xFF72D6A4),
        statusWarn: Color(0xFFF0C16F),
        statusErr: Color(0xFFFFAEA7),
        statusBusy: Color(0xFF8AA4FF),
      ),
      (PocketPalette.native, false) => const PocketTokens(
        paper: Color(0xFFFAF9F5),
        surface: Color(0xFFFFFFFF),
        surfaceElevated: Color(0xFFF2EFE8),
        panel: Color(0xFFF5EAE3),
        panelDetail: Color(0xFF5D4C42),
        ink: Color(0xFF1D1B16),
        inkMuted: Color(0xFF645E53),
        hairline: Color(0xFFE3DDD1),
        primary: Color(0xFFB64E2D),
        onPrimary: Color(0xFFFFFFFF),
        primarySoft: Color(0xFFF6E4DC),
        onPrimarySoft: Color(0xFF6F2B14),
        userBubble: Color(0xFFEFECE4),
        userBubbleBorder: Color(0xFFDFD9CB),
        codeBg: Color(0xFFF4F1EA),
        codeHeaderBg: Color(0xFFECE8DF),
        codeBorder: Color(0xFFE0DAD0),
        thinkingBg: Color(0xFFF5F2EC),
        thinkingAccent: Color(0xFF8C725D),
        composerBg: Color(0xFFFFFFFF),
        composerBorder: Color(0xFFDAD2C4),
        statusOk: Color(0xFF3D7A2A),
        statusWarn: Color(0xFF9A6A00),
        statusErr: Color(0xFFB53628),
        statusBusy: Color(0xFFB64E2D),
      ),
      (PocketPalette.native, true) => const PocketTokens(
        paper: Color(0xFF1C1B1A),
        surface: Color(0xFF242321),
        surfaceElevated: Color(0xFF2D2B28),
        panel: Color(0xFF332620),
        panelDetail: Color(0xFFD0C3BA),
        ink: Color(0xFFEBE7DF),
        inkMuted: Color(0xFFA7A095),
        hairline: Color(0xFF383530),
        primary: Color(0xFFE4896B),
        onPrimary: Color(0xFF3B190D),
        primarySoft: Color(0xFF3C2A22),
        onPrimarySoft: Color(0xFFF7D5C9),
        userBubble: Color(0xFF322C27),
        userBubbleBorder: Color(0xFF453D36),
        codeBg: Color(0xFF171614),
        codeHeaderBg: Color(0xFF201F1C),
        codeBorder: Color(0xFF36332D),
        thinkingBg: Color(0xFF23211E),
        thinkingAccent: Color(0xFFB59A84),
        composerBg: Color(0xFF242321),
        composerBorder: Color(0xFF433F39),
        statusOk: Color(0xFF89CF73),
        statusWarn: Color(0xFFECC16E),
        statusErr: Color(0xFFFFAEA4),
        statusBusy: Color(0xFFE4896B),
      ),
      (PocketPalette.dusk, false) => const PocketTokens(
        paper: Color(0xFFF5F3FA),
        surface: Color(0xFFFCFBFF),
        surfaceElevated: Color(0xFFECE7F5),
        panel: Color(0xFFEBE3FA),
        panelDetail: Color(0xFF53456B),
        ink: Color(0xFF231E2E),
        inkMuted: Color(0xFF5F576E),
        hairline: Color(0xFFDFD9EB),
        primary: Color(0xFF6B529E),
        onPrimary: Color(0xFFFFFFFF),
        primarySoft: Color(0xFFEAE2F8),
        onPrimarySoft: Color(0xFF3B2863),
        userBubble: Color(0xFFEAE3F8),
        userBubbleBorder: Color(0xFFD6C9EE),
        codeBg: Color(0xFFF4F1F9),
        codeHeaderBg: Color(0xFFEAE4F4),
        codeBorder: Color(0xFFDDD5EA),
        thinkingBg: Color(0xFFF0ECF7),
        thinkingAccent: Color(0xFF7B66A6),
        composerBg: Color(0xFFFCFBFF),
        composerBorder: Color(0xFFD4CCE3),
        statusOk: Color(0xFF2E7855),
        statusWarn: Color(0xFF966308),
        statusErr: Color(0xFFAE3446),
        statusBusy: Color(0xFF6B529E),
      ),
      (PocketPalette.dusk, true) => const PocketTokens(
        paper: Color(0xFF1B1924),
        surface: Color(0xFF23202E),
        surfaceElevated: Color(0xFF2C283A),
        panel: Color(0xFF312844),
        panelDetail: Color(0xFFC9BEDB),
        ink: Color(0xFFEAE7F2),
        inkMuted: Color(0xFFABA3BC),
        hairline: Color(0xFF3A3548),
        primary: Color(0xFFBCA5EB),
        onPrimary: Color(0xFF281945),
        primarySoft: Color(0xFF352C4C),
        onPrimarySoft: Color(0xFFE2D8FA),
        userBubble: Color(0xFF332A48),
        userBubbleBorder: Color(0xFF473B61),
        codeBg: Color(0xFF16141E),
        codeHeaderBg: Color(0xFF1E1B28),
        codeBorder: Color(0xFF373245),
        thinkingBg: Color(0xFF221E2D),
        thinkingAccent: Color(0xFF9E8CC9),
        composerBg: Color(0xFF23202E),
        composerBorder: Color(0xFF433D54),
        statusOk: Color(0xFF7ED6AA),
        statusWarn: Color(0xFFF0C273),
        statusErr: Color(0xFFFFA9B4),
        statusBusy: Color(0xFFBCA5EB),
      ),
      (PocketPalette.zhuyue, false) => const PocketTokens(
        paper: Color(0xFFF5F5F6),
        surface: Color(0xFFFFFFFF),
        surfaceElevated: Color(0xFFEBECEF),
        panel: Color(0xFFEAECEF),
        panelDetail: Color(0xFF4C515C),
        ink: Color(0xFF16181D),
        inkMuted: Color(0xFF5B606B),
        hairline: Color(0xFFDCDFE4),
        primary: Color(0xFF2B303A),
        onPrimary: Color(0xFFFFFFFF),
        primarySoft: Color(0xFFE4E7EC),
        onPrimarySoft: Color(0xFF181B22),
        userBubble: Color(0xFFEAECEF),
        userBubbleBorder: Color(0xFFD6DAE0),
        codeBg: Color(0xFFF3F4F6),
        codeHeaderBg: Color(0xFFEAECEF),
        codeBorder: Color(0xFFDADDE2),
        thinkingBg: Color(0xFFF0F1F4),
        thinkingAccent: Color(0xFF6B7280),
        composerBg: Color(0xFFFFFFFF),
        composerBorder: Color(0xFFD0D4DB),
        statusOk: Color(0xFF1F7A4C),
        statusWarn: Color(0xFF916100),
        statusErr: Color(0xFFB3322E),
        statusBusy: Color(0xFF3E4756),
      ),
      (PocketPalette.zhuyue, true) => const PocketTokens(
        paper: Color(0xFF121316),
        surface: Color(0xFF1B1D22),
        surfaceElevated: Color(0xFF24272E),
        panel: Color(0xFF262A32),
        panelDetail: Color(0xFFC2C8D4),
        ink: Color(0xFFEBEDF0),
        inkMuted: Color(0xFF9BA1AE),
        hairline: Color(0xFF2F333C),
        primary: Color(0xFFD4DAE5),
        onPrimary: Color(0xFF15181E),
        primarySoft: Color(0xFF2A2E38),
        onPrimarySoft: Color(0xFFEBEDF2),
        userBubble: Color(0xFF282C35),
        userBubbleBorder: Color(0xFF3A3F4B),
        codeBg: Color(0xFF0E0F12),
        codeHeaderBg: Color(0xFF17191E),
        codeBorder: Color(0xFF2B2F38),
        thinkingBg: Color(0xFF181A1F),
        thinkingAccent: Color(0xFF8C94A4),
        composerBg: Color(0xFF1B1D22),
        composerBorder: Color(0xFF383D48),
        statusOk: Color(0xFF72D6A4),
        statusWarn: Color(0xFFF0C26D),
        statusErr: Color(0xFFFFA8A0),
        statusBusy: Color(0xFFD4DAE5),
      ),
    };
  }

  @override
  PocketTokens copyWith({
    Color? paper,
    Color? surface,
    Color? surfaceElevated,
    Color? panel,
    Color? panelDetail,
    Color? ink,
    Color? inkMuted,
    Color? hairline,
    Color? primary,
    Color? onPrimary,
    Color? primarySoft,
    Color? onPrimarySoft,
    Color? userBubble,
    Color? userBubbleBorder,
    Color? codeBg,
    Color? codeHeaderBg,
    Color? codeBorder,
    Color? thinkingBg,
    Color? thinkingAccent,
    Color? composerBg,
    Color? composerBorder,
    Color? statusOk,
    Color? statusWarn,
    Color? statusErr,
    Color? statusBusy,
  }) => PocketTokens(
    paper: paper ?? this.paper,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    panel: panel ?? this.panel,
    panelDetail: panelDetail ?? this.panelDetail,
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    hairline: hairline ?? this.hairline,
    primary: primary ?? this.primary,
    onPrimary: onPrimary ?? this.onPrimary,
    primarySoft: primarySoft ?? this.primarySoft,
    onPrimarySoft: onPrimarySoft ?? this.onPrimarySoft,
    userBubble: userBubble ?? this.userBubble,
    userBubbleBorder: userBubbleBorder ?? this.userBubbleBorder,
    codeBg: codeBg ?? this.codeBg,
    codeHeaderBg: codeHeaderBg ?? this.codeHeaderBg,
    codeBorder: codeBorder ?? this.codeBorder,
    thinkingBg: thinkingBg ?? this.thinkingBg,
    thinkingAccent: thinkingAccent ?? this.thinkingAccent,
    composerBg: composerBg ?? this.composerBg,
    composerBorder: composerBorder ?? this.composerBorder,
    statusOk: statusOk ?? this.statusOk,
    statusWarn: statusWarn ?? this.statusWarn,
    statusErr: statusErr ?? this.statusErr,
    statusBusy: statusBusy ?? this.statusBusy,
  );

  @override
  PocketTokens lerp(covariant ThemeExtension<PocketTokens>? other, double t) {
    if (other is! PocketTokens) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return PocketTokens(
      paper: l(paper, other.paper),
      surface: l(surface, other.surface),
      surfaceElevated: l(surfaceElevated, other.surfaceElevated),
      panel: l(panel, other.panel),
      panelDetail: l(panelDetail, other.panelDetail),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      hairline: l(hairline, other.hairline),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      primarySoft: l(primarySoft, other.primarySoft),
      onPrimarySoft: l(onPrimarySoft, other.onPrimarySoft),
      userBubble: l(userBubble, other.userBubble),
      userBubbleBorder: l(userBubbleBorder, other.userBubbleBorder),
      codeBg: l(codeBg, other.codeBg),
      codeHeaderBg: l(codeHeaderBg, other.codeHeaderBg),
      codeBorder: l(codeBorder, other.codeBorder),
      thinkingBg: l(thinkingBg, other.thinkingBg),
      thinkingAccent: l(thinkingAccent, other.thinkingAccent),
      composerBg: l(composerBg, other.composerBg),
      composerBorder: l(composerBorder, other.composerBorder),
      statusOk: l(statusOk, other.statusOk),
      statusWarn: l(statusWarn, other.statusWarn),
      statusErr: l(statusErr, other.statusErr),
      statusBusy: l(statusBusy, other.statusBusy),
    );
  }
}

PocketTokens tokensOf(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<PocketTokens>() ??
      PocketTokens.of(PocketPalette.jade, theme.brightness);
}

ThemeData buildPocketTheme(
  PocketPalette palette,
  Brightness brightness,
  String uiFont,
  SystemUiOverlayStyle Function(Brightness, Color) bars,
) {
  final dark = brightness == Brightness.dark;
  final t = PocketTokens.of(palette, brightness);
  final base = ColorScheme.fromSeed(
    seedColor: palette.swatchLight,
    brightness: brightness,
  );
  final scheme = base.copyWith(
    primary: t.primary,
    onPrimary: t.onPrimary,
    primaryContainer: t.primarySoft,
    onPrimaryContainer: t.onPrimarySoft,
    secondary: dark ? const Color(0xFFB3BED2) : const Color(0xFF4E5B6E),
    surface: t.surface,
    onSurface: t.ink,
    onSurfaceVariant: t.inkMuted,
    surfaceContainerLowest: dark ? t.paper : t.surface,
    surfaceContainerLow: t.codeBg,
    surfaceContainer: t.surfaceElevated,
    surfaceContainerHigh: t.surfaceElevated,
    surfaceContainerHighest: dark
        ? Color.lerp(t.surfaceElevated, Colors.white, 0.06)!
        : Color.lerp(t.surfaceElevated, Colors.black, 0.04)!,
    outlineVariant: t.hairline,
    error: t.statusErr,
  );
  final family = uiFont == 'system' ? null : uiFont;
  final fallback = uiFont == 'system' ? null : const ['Noto'];
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    extensions: [t],
    fontFamily: family,
    fontFamilyFallback: fallback,
    scaffoldBackgroundColor: t.paper,
    appBarTheme: AppBarTheme(
      systemOverlayStyle: bars(brightness, t.paper),
      backgroundColor: t.paper,
      foregroundColor: t.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontFamily: family,
        fontFamilyFallback: fallback,
        color: t.ink,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    ),
    dividerTheme: DividerThemeData(color: t.hairline, space: 1, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: t.hairline),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: t.hairline),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.surface,
      modalBackgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: t.hairline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: t.surface,
      selectedColor: t.primarySoft,
      side: BorderSide(color: t.hairline),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(fontSize: 13, color: t.ink, fontFamily: family),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: 10,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: t.primarySoft,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontFamily: family,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? t.primary : t.inkMuted,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 46),
        side: BorderSide(color: t.hairline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? t.surfaceElevated : t.ink,
      contentTextStyle: TextStyle(
        color: dark ? t.ink : Colors.white,
        fontFamily: family,
        fontSize: 14,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}
