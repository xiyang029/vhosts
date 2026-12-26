import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// shadcn/ui base-nova（neutral）设计令牌。
const vhostsBackground = Color(0xFFFFFFFF);
const vhostsForeground = Color(0xFF0A0A0A);
const vhostsCard = Color(0xFFFFFFFF);
const vhostsPopover = Color(0xFFFFFFFF);
const vhostsPrimary = Color(0xFF171717);
const vhostsPrimaryForeground = Color(0xFFFAFAFA);
const vhostsSecondary = Color(0xFFF5F5F5);
const vhostsSecondaryForeground = Color(0xFF171717);
const vhostsMuted = Color(0xFFF5F5F5);
const vhostsMutedForeground = Color(0xFF737373);
const vhostsAccent = Color(0xFFF5F5F5);
const vhostsAccentForeground = Color(0xFF171717);
const vhostsDestructive = Color(0xFFE7000B);
const vhostsDestructiveForeground = Color(0xFFFAFAFA);
const vhostsBorder = Color(0xFFE5E5E5);
const vhostsInput = Color(0xFFE5E5E5);
const vhostsRing = Color(0xFFA1A1A1);
const vhostsRingSoft = Color(0x80A1A1A1);
const vhostsSuccess = Color(0xFF027A48);
const vhostsWarning = Color(0xFFB54708);

const BorderRadius vhostsRadiusSm = BorderRadius.all(Radius.circular(8));
const BorderRadius vhostsRadius = BorderRadius.all(Radius.circular(10));
const BorderRadius vhostsRadiusXl = BorderRadius.all(Radius.circular(14));

const Duration _motion = Duration(milliseconds: 150);

void showVhostsToast(
  BuildContext context,
  String message, {
  bool long = false,
}) {
  if (!context.mounted ||
      message.isEmpty ||
      kIsWeb ||
      defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  Fluttertoast.showToast(
    msg: message,
    toastLength: long ? Toast.LENGTH_LONG : Toast.LENGTH_SHORT,
  );
}

ShadThemeData buildVhostsShadTheme() {
  const labelStyle = TextStyle(
    fontSize: 14,
    height: 14 / 14,
    fontWeight: FontWeight.w500,
    color: vhostsForeground,
  );
  const bodyStyle = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    color: vhostsForeground,
  );
  const mutedStyle = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    color: vhostsMutedForeground,
  );
  const buttonStyle = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
  );
  const titleStyle = TextStyle(
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w500,
    color: vhostsForeground,
  );
  const badgePadding = EdgeInsets.symmetric(horizontal: 8, vertical: 2);
  final controlBorder = ShadBorder.all(
    color: vhostsInput,
    width: 1,
    radius: vhostsRadius,
  );
  final controlFocusedBorder = ShadBorder.all(
    color: vhostsRing,
    width: 1,
    radius: vhostsRadius,
  );
  final transparentBorder = ShadBorder.all(
    color: const Color(0x00000000),
    width: 1,
    radius: vhostsRadius,
  );
  final noBorder = ShadBorder.all(
    color: const Color(0x00000000),
    width: 0,
    radius: vhostsRadius,
  );
  final focusRing = ShadBorder.all(
    color: vhostsRingSoft,
    width: 3,
    radius: vhostsRadius,
  );

  ShadButtonTheme buttonTheme({
    Color? backgroundColor,
    Color? hoverBackgroundColor,
    Color? foregroundColor,
    Color? hoverForegroundColor = vhostsForeground,
    required ShadBorder border,
    ShadBorder? focusedBorder,
  }) {
    return ShadButtonTheme(
      backgroundColor: backgroundColor,
      hoverBackgroundColor: hoverBackgroundColor,
      pressedBackgroundColor: hoverBackgroundColor ?? backgroundColor,
      foregroundColor: foregroundColor,
      hoverForegroundColor: hoverForegroundColor,
      pressedForegroundColor: hoverForegroundColor,
      textStyle: buttonStyle,
      gap: 6,
      cursor: SystemMouseCursors.click,
      decoration: ShadDecoration(
        border: border,
        focusedBorder: focusedBorder ?? controlFocusedBorder,
        secondaryBorder: ShadBorder.none,
        secondaryFocusedBorder: focusRing,
      ),
    );
  }

  const dialogTheme = ShadDialogTheme(
    useSafeArea: false,
    backgroundColor: vhostsPopover,
    radius: vhostsRadiusXl,
    border: Border.fromBorderSide(BorderSide(color: Color(0x1A0A0A0A))),
    shadows: <BoxShadow>[],
    padding: EdgeInsets.all(16),
    gap: 12,
    actionsAxis: Axis.horizontal,
    actionsMainAxisSize: MainAxisSize.max,
    actionsMainAxisAlignment: MainAxisAlignment.end,
    actionsGap: 8,
    constraints: BoxConstraints(maxWidth: 384),
    removeBorderRadiusWhenTiny: false,
    expandActionsWhenTiny: false,
    titleStyle: titleStyle,
    descriptionStyle: mutedStyle,
  );

  return ShadThemeData(
    radius: vhostsRadius,
    colorScheme: const ShadColorScheme(
      background: vhostsBackground,
      foreground: vhostsForeground,
      card: vhostsCard,
      cardForeground: vhostsForeground,
      popover: vhostsPopover,
      popoverForeground: vhostsForeground,
      primary: vhostsPrimary,
      primaryForeground: vhostsPrimaryForeground,
      secondary: vhostsSecondary,
      secondaryForeground: vhostsSecondaryForeground,
      muted: vhostsMuted,
      mutedForeground: vhostsMutedForeground,
      accent: vhostsAccent,
      accentForeground: vhostsAccentForeground,
      destructive: vhostsDestructive,
      destructiveForeground: vhostsDestructiveForeground,
      border: vhostsBorder,
      input: vhostsInput,
      ring: vhostsRing,
      selection: Color(0x33171717),
    ),
    decoration: ShadDecoration(
      secondaryBorder: noBorder,
      secondaryFocusedBorder: focusRing,
      errorBorder: ShadBorder.all(
        color: vhostsDestructive,
        width: 1,
        radius: vhostsRadius,
      ),
      secondaryErrorBorder: ShadBorder.all(
        color: Color(0x33E7000B),
        width: 3,
        radius: vhostsRadius,
      ),
      labelStyle: labelStyle,
      descriptionStyle: mutedStyle,
      errorStyle: TextStyle(
        fontSize: 14,
        height: 20 / 14,
        color: vhostsDestructive,
      ),
      labelPadding: EdgeInsets.only(bottom: 8),
      descriptionPadding: EdgeInsets.only(top: 6),
      errorPadding: EdgeInsets.only(top: 6),
    ),
    buttonSizesTheme: const ShadButtonSizesTheme(
      regular: ShadButtonSizeTheme(
        height: 32,
        padding: EdgeInsets.symmetric(horizontal: 10),
      ),
    ),
    primaryButtonTheme: buttonTheme(
      backgroundColor: vhostsPrimary,
      hoverBackgroundColor: vhostsPrimary.withValues(alpha: .8),
      foregroundColor: vhostsPrimaryForeground,
      hoverForegroundColor: vhostsPrimaryForeground,
      border: transparentBorder,
    ),
    outlineButtonTheme: buttonTheme(
      backgroundColor: vhostsBackground,
      hoverBackgroundColor: vhostsMuted,
      foregroundColor: vhostsForeground,
      border: ShadBorder.all(
        color: vhostsBorder,
        width: 1,
        radius: vhostsRadius,
      ),
    ),
    ghostButtonTheme: buttonTheme(
      backgroundColor: const Color(0x00000000),
      hoverBackgroundColor: vhostsMuted,
      foregroundColor: vhostsForeground,
      border: transparentBorder,
    ),
    destructiveButtonTheme: buttonTheme(
      backgroundColor: vhostsDestructive.withValues(alpha: .1),
      hoverBackgroundColor: vhostsDestructive.withValues(alpha: .2),
      foregroundColor: vhostsDestructive,
      hoverForegroundColor: vhostsDestructive,
      border: transparentBorder,
    ),
    cardTheme: ShadCardTheme(
      backgroundColor: vhostsCard,
      padding: const EdgeInsets.all(16),
      radius: vhostsRadiusXl,
      border: ShadBorder.all(
        color: const Color(0x1A0A0A0A),
        width: 1,
        radius: vhostsRadiusXl,
      ),
      shadows: const <BoxShadow>[],
      clipBehavior: Clip.antiAlias,
    ),
    inputTheme: ShadInputTheme(
      style: bodyStyle,
      placeholderStyle: mutedStyle,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      gap: 8,
      decoration: ShadDecoration(
        border: controlBorder,
        focusedBorder: controlFocusedBorder,
        secondaryBorder: noBorder,
        secondaryFocusedBorder: focusRing,
      ),
    ),
    tabsTheme: ShadTabsTheme(
      gap: 0,
      padding: EdgeInsets.all(3),
      decoration: ShadDecoration(
        color: vhostsMuted,
        border: ShadBorder.all(radius: vhostsRadius, width: 0),
        secondaryBorder: ShadBorder.none,
      ),
      tabPadding: EdgeInsets.symmetric(horizontal: 8),
      tabBackgroundColor: Color(0x00000000),
      tabHoverBackgroundColor: Color(0x00000000),
      tabSelectedBackgroundColor: vhostsBackground,
      tabSelectedHoverBackgroundColor: vhostsBackground,
      tabSelectedShadows: ShadShadows.sm,
      tabForegroundColor: Color(0x990A0A0A),
      tabHoverForegroundColor: vhostsForeground,
      tabSelectedForegroundColor: vhostsForeground,
      tabTextStyle: buttonStyle,
      tabDecoration: ShadDecoration(
        border: ShadBorder.all(radius: vhostsRadiusSm, width: 0),
        secondaryBorder: ShadBorder.none,
        secondaryFocusedBorder: ShadBorder.all(
          color: vhostsRingSoft,
          width: 3,
          radius: vhostsRadiusSm,
        ),
      ),
      tabSelectedDecoration: ShadDecoration(
        border: ShadBorder.all(radius: vhostsRadiusSm, width: 0),
        secondaryBorder: ShadBorder.none,
        secondaryFocusedBorder: ShadBorder.all(
          color: vhostsRingSoft,
          width: 3,
          radius: vhostsRadiusSm,
        ),
      ),
    ),
    switchTheme: ShadSwitchTheme(
      width: 32,
      height: 18.4,
      margin: 1.2,
      duration: _motion,
      thumbColor: vhostsBackground,
      uncheckedTrackColor: vhostsInput,
      checkedTrackColor: vhostsPrimary,
      decoration: ShadDecoration(
        border: ShadBorder.all(
          radius: BorderRadius.all(Radius.circular(999)),
          width: 0,
        ),
        secondaryBorder: ShadBorder.none,
        secondaryFocusedBorder: ShadBorder.all(
          color: vhostsRingSoft,
          width: 3,
          radius: BorderRadius.all(Radius.circular(999)),
        ),
      ),
    ),
    primaryBadgeTheme: const ShadBadgeTheme(
      backgroundColor: vhostsPrimary,
      foregroundColor: vhostsPrimaryForeground,
      padding: badgePadding,
    ),
    outlineBadgeTheme: const ShadBadgeTheme(
      foregroundColor: vhostsForeground,
      padding: badgePadding,
    ),
    tooltipTheme: ShadTooltipTheme(
      waitDuration: Duration.zero,
      duration: const Duration(milliseconds: 100),
      reverseDuration: const Duration(milliseconds: 100),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: const ShadDecoration(
        color: vhostsForeground,
        border: ShadBorder.none,
        shadows: <BoxShadow>[],
      ),
    ),
    alertDialogTheme: dialogTheme,
    sheetTheme: const ShadSheetTheme(
      useSafeArea: false,
      backgroundColor: vhostsPopover,
      radius: BorderRadius.zero,
      border: Border(top: BorderSide(color: vhostsBorder)),
      shadows: ShadShadows.lg,
      padding: EdgeInsets.all(16),
      gap: 16,
      actionsAxis: Axis.vertical,
      actionsMainAxisSize: MainAxisSize.max,
      actionsMainAxisAlignment: MainAxisAlignment.end,
      removeBorderRadiusWhenTiny: false,
      expandActionsWhenTiny: false,
      titleStyle: titleStyle,
      descriptionStyle: mutedStyle,
    ),
  );
}
