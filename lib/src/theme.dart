import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Colours and text styles of [DocumentPreview] and [DocumentThumbnail].
///
/// Add it to your [ThemeData.extensions] to restyle every preview, or wrap a subtree
/// in a [Theme] that carries one. Unset values follow the app's [ColorScheme] and
/// [TextTheme], so light and dark themes work without configuration. Document pages
/// themselves stay white, like paper.
@immutable
class DocumentPreviewTheme extends ThemeExtension<DocumentPreviewTheme> with Diagnosticable {
  const DocumentPreviewTheme({
    this.backgroundColor,
    this.borderRadius,
    this.pageShadow,
    this.pageBorderRadius,
    this.progressColor,
    this.progressTrackColor,
    this.titleStyle,
    this.messageStyle,
    this.iconColor,
    this.pageIndicatorColor,
    this.pageIndicatorTextStyle,
    this.scrollbarThumbColor,
    this.scrollbarTrackColor,
    this.highlightColor,
    this.currentHighlightColor,
    this.thumbnailBackgroundColor,
    this.iconBackgroundColor,
    this.passwordFieldDecoration,
    this.passwordButtonStyle,
  });

  /// Behind the pages, and behind the loading and unavailable messages.
  final Color? backgroundColor;

  /// Corner radius of the preview itself.
  final double? borderRadius;

  /// Shadow under each page.
  final List<BoxShadow>? pageShadow;

  /// Corner radius of each page.
  final double? pageBorderRadius;

  /// Loading spinner.
  final Color? progressColor;
  final Color? progressTrackColor;

  /// Title and body text of the loading, unavailable and password states.
  final TextStyle? titleStyle;
  final TextStyle? messageStyle;

  /// Icon of the unavailable and password states.
  final Color? iconColor;

  /// "Page x of y" badge.
  final Color? pageIndicatorColor;
  final TextStyle? pageIndicatorTextStyle;

  /// PDF page scrollbar.
  final Color? scrollbarThumbColor;
  final Color? scrollbarTrackColor;

  /// Search matches, and the match the search is on. Drawn over white pages, so keep
  /// them translucent.
  final Color? highlightColor;
  final Color? currentHighlightColor;

  /// Frame around [DocumentThumbnail] images.
  final Color? thumbnailBackgroundColor;

  /// Circle behind the icon of the unavailable and password states.
  final Color? iconBackgroundColor;

  /// Password field of the default prompt. Its label, error text and show/hide
  /// button are added on top; anything unset follows the app's
  /// [InputDecorationTheme] (an outlined field by default).
  final InputDecoration? passwordFieldDecoration;

  /// Round arrow (submit) button at the end of the default prompt's field: an
  /// [IconButton.filled], merged over the app's [IconButtonThemeData].
  final ButtonStyle? passwordButtonStyle;

  /// The theme in effect at [context]: the [DocumentPreviewTheme] extension of the
  /// ambient [Theme], with every unset value filled in from its colour scheme.
  static DocumentPreviewTheme of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final defaults = DocumentPreviewTheme(
      backgroundColor: scheme.surfaceContainerLow,
      borderRadius: 12,
      pageShadow: [
        BoxShadow(
          color: scheme.shadow.withValues(alpha: 0.12),
          offset: const Offset(0, 2),
          blurRadius: 6,
        ),
      ],
      pageBorderRadius: 3,
      progressColor: scheme.primary,
      progressTrackColor: scheme.primary.withValues(alpha: 0.12),
      titleStyle: (text.titleMedium ?? const TextStyle(fontSize: 16)).copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.bold,
      ),
      messageStyle: (text.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
        color: scheme.onSurfaceVariant,
      ),
      iconColor: scheme.onSurfaceVariant,
      pageIndicatorColor: scheme.inverseSurface.withValues(alpha: 0.8),
      pageIndicatorTextStyle: (text.labelSmall ?? const TextStyle(fontSize: 10)).copyWith(
        color: scheme.onInverseSurface,
        letterSpacing: 0.4,
      ),
      scrollbarThumbColor: scheme.outline,
      scrollbarTrackColor: scheme.outlineVariant,
      // Pages are white in light and dark mode, so these stay paper-friendly.
      highlightColor: const Color(0x66FFD600),
      currentHighlightColor: const Color(0x99FF8F00),
      thumbnailBackgroundColor: scheme.surfaceContainerHighest,
      iconBackgroundColor: scheme.surfaceContainerHighest,
      passwordFieldDecoration: const InputDecoration(border: OutlineInputBorder()),
    );
    final custom = theme.extension<DocumentPreviewTheme>();
    return custom == null ? defaults : defaults._overriddenBy(custom);
  }

  DocumentPreviewTheme _overriddenBy(DocumentPreviewTheme o) => DocumentPreviewTheme(
    backgroundColor: o.backgroundColor ?? backgroundColor,
    borderRadius: o.borderRadius ?? borderRadius,
    pageShadow: o.pageShadow ?? pageShadow,
    pageBorderRadius: o.pageBorderRadius ?? pageBorderRadius,
    progressColor: o.progressColor ?? progressColor,
    progressTrackColor: o.progressTrackColor ?? progressTrackColor,
    titleStyle: titleStyle?.merge(o.titleStyle) ?? o.titleStyle,
    messageStyle: messageStyle?.merge(o.messageStyle) ?? o.messageStyle,
    iconColor: o.iconColor ?? iconColor,
    pageIndicatorColor: o.pageIndicatorColor ?? pageIndicatorColor,
    pageIndicatorTextStyle:
        pageIndicatorTextStyle?.merge(o.pageIndicatorTextStyle) ?? o.pageIndicatorTextStyle,
    scrollbarThumbColor: o.scrollbarThumbColor ?? scrollbarThumbColor,
    scrollbarTrackColor: o.scrollbarTrackColor ?? scrollbarTrackColor,
    highlightColor: o.highlightColor ?? highlightColor,
    currentHighlightColor: o.currentHighlightColor ?? currentHighlightColor,
    thumbnailBackgroundColor: o.thumbnailBackgroundColor ?? thumbnailBackgroundColor,
    iconBackgroundColor: o.iconBackgroundColor ?? iconBackgroundColor,
    passwordFieldDecoration: o.passwordFieldDecoration ?? passwordFieldDecoration,
    passwordButtonStyle: passwordButtonStyle?.merge(o.passwordButtonStyle) ?? o.passwordButtonStyle,
  );

  @override
  DocumentPreviewTheme copyWith({
    Color? backgroundColor,
    double? borderRadius,
    List<BoxShadow>? pageShadow,
    double? pageBorderRadius,
    Color? progressColor,
    Color? progressTrackColor,
    TextStyle? titleStyle,
    TextStyle? messageStyle,
    Color? iconColor,
    Color? pageIndicatorColor,
    TextStyle? pageIndicatorTextStyle,
    Color? scrollbarThumbColor,
    Color? scrollbarTrackColor,
    Color? highlightColor,
    Color? currentHighlightColor,
    Color? thumbnailBackgroundColor,
    Color? iconBackgroundColor,
    InputDecoration? passwordFieldDecoration,
    ButtonStyle? passwordButtonStyle,
  }) => DocumentPreviewTheme(
    backgroundColor: backgroundColor ?? this.backgroundColor,
    borderRadius: borderRadius ?? this.borderRadius,
    pageShadow: pageShadow ?? this.pageShadow,
    pageBorderRadius: pageBorderRadius ?? this.pageBorderRadius,
    progressColor: progressColor ?? this.progressColor,
    progressTrackColor: progressTrackColor ?? this.progressTrackColor,
    titleStyle: titleStyle ?? this.titleStyle,
    messageStyle: messageStyle ?? this.messageStyle,
    iconColor: iconColor ?? this.iconColor,
    pageIndicatorColor: pageIndicatorColor ?? this.pageIndicatorColor,
    pageIndicatorTextStyle: pageIndicatorTextStyle ?? this.pageIndicatorTextStyle,
    scrollbarThumbColor: scrollbarThumbColor ?? this.scrollbarThumbColor,
    scrollbarTrackColor: scrollbarTrackColor ?? this.scrollbarTrackColor,
    highlightColor: highlightColor ?? this.highlightColor,
    currentHighlightColor: currentHighlightColor ?? this.currentHighlightColor,
    thumbnailBackgroundColor: thumbnailBackgroundColor ?? this.thumbnailBackgroundColor,
    iconBackgroundColor: iconBackgroundColor ?? this.iconBackgroundColor,
    passwordFieldDecoration: passwordFieldDecoration ?? this.passwordFieldDecoration,
    passwordButtonStyle: passwordButtonStyle ?? this.passwordButtonStyle,
  );

  @override
  DocumentPreviewTheme lerp(DocumentPreviewTheme? other, double t) {
    if (other == null) return this;
    return DocumentPreviewTheme(
      backgroundColor: Color.lerp(backgroundColor, other.backgroundColor, t),
      borderRadius: lerpDouble(borderRadius, other.borderRadius, t),
      pageShadow: BoxShadow.lerpList(pageShadow, other.pageShadow, t),
      pageBorderRadius: lerpDouble(pageBorderRadius, other.pageBorderRadius, t),
      progressColor: Color.lerp(progressColor, other.progressColor, t),
      progressTrackColor: Color.lerp(progressTrackColor, other.progressTrackColor, t),
      titleStyle: TextStyle.lerp(titleStyle, other.titleStyle, t),
      messageStyle: TextStyle.lerp(messageStyle, other.messageStyle, t),
      iconColor: Color.lerp(iconColor, other.iconColor, t),
      pageIndicatorColor: Color.lerp(pageIndicatorColor, other.pageIndicatorColor, t),
      pageIndicatorTextStyle: TextStyle.lerp(
        pageIndicatorTextStyle,
        other.pageIndicatorTextStyle,
        t,
      ),
      scrollbarThumbColor: Color.lerp(scrollbarThumbColor, other.scrollbarThumbColor, t),
      scrollbarTrackColor: Color.lerp(scrollbarTrackColor, other.scrollbarTrackColor, t),
      highlightColor: Color.lerp(highlightColor, other.highlightColor, t),
      currentHighlightColor: Color.lerp(currentHighlightColor, other.currentHighlightColor, t),
      thumbnailBackgroundColor: Color.lerp(
        thumbnailBackgroundColor,
        other.thumbnailBackgroundColor,
        t,
      ),
      iconBackgroundColor: Color.lerp(iconBackgroundColor, other.iconBackgroundColor, t),
      passwordFieldDecoration: t < 0.5 ? passwordFieldDecoration : other.passwordFieldDecoration,
      passwordButtonStyle: ButtonStyle.lerp(passwordButtonStyle, other.passwordButtonStyle, t),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ColorProperty('backgroundColor', backgroundColor))
      ..add(ColorProperty('progressColor', progressColor))
      ..add(ColorProperty('highlightColor', highlightColor))
      ..add(ColorProperty('currentHighlightColor', currentHighlightColor));
  }

  @override
  bool operator ==(Object other) =>
      other is DocumentPreviewTheme &&
      other.backgroundColor == backgroundColor &&
      other.borderRadius == borderRadius &&
      listEquals(other.pageShadow, pageShadow) &&
      other.pageBorderRadius == pageBorderRadius &&
      other.progressColor == progressColor &&
      other.progressTrackColor == progressTrackColor &&
      other.titleStyle == titleStyle &&
      other.messageStyle == messageStyle &&
      other.iconColor == iconColor &&
      other.pageIndicatorColor == pageIndicatorColor &&
      other.pageIndicatorTextStyle == pageIndicatorTextStyle &&
      other.scrollbarThumbColor == scrollbarThumbColor &&
      other.scrollbarTrackColor == scrollbarTrackColor &&
      other.highlightColor == highlightColor &&
      other.currentHighlightColor == currentHighlightColor &&
      other.thumbnailBackgroundColor == thumbnailBackgroundColor &&
      other.iconBackgroundColor == iconBackgroundColor &&
      other.passwordFieldDecoration == passwordFieldDecoration &&
      other.passwordButtonStyle == passwordButtonStyle;

  @override
  int get hashCode => Object.hash(
    backgroundColor,
    borderRadius,
    Object.hashAll(pageShadow ?? const []),
    pageBorderRadius,
    progressColor,
    progressTrackColor,
    titleStyle,
    messageStyle,
    iconColor,
    pageIndicatorColor,
    pageIndicatorTextStyle,
    scrollbarThumbColor,
    scrollbarTrackColor,
    highlightColor,
    currentHighlightColor,
    thumbnailBackgroundColor,
    iconBackgroundColor,
    passwordFieldDecoration,
    passwordButtonStyle,
  );
}
