import 'dart:ui';
import 'package:xml/xml.dart';

/// Subset of structural CSS properties honored by [NativeFlutterReaderEngine].
///
/// Colors, base font size, and line height are owned by [ReaderSettings];
/// structural typography (weights, italics, alignment, indents, margins,
/// small-caps, super/subscript, `display: none`) comes from EPUB CSS.
class CssStyleRule {
  final FontWeight? fontWeight;
  final FontStyle? fontStyle;
  final TextDecoration? textDecoration;
  final bool? isSuperscript;
  final bool? isSubscript;
  final bool? isSmallCaps;
  final TextAlign? textAlign;
  final double? marginTop;
  final double? marginBottom;
  final double? marginLeft;
  final double? marginRight;
  final double? textIndent;
  final double? fontSizeScale;
  final double? lineHeightScale;
  final double? letterSpacing;
  final String? fontFamily;
  final bool? displayNone;
  final bool? isMonospace;
  final String? listStyleType;

  const CssStyleRule({
    this.fontWeight,
    this.fontStyle,
    this.textDecoration,
    this.isSuperscript,
    this.isSubscript,
    this.isSmallCaps,
    this.textAlign,
    this.marginTop,
    this.marginBottom,
    this.marginLeft,
    this.marginRight,
    this.textIndent,
    this.fontSizeScale,
    this.lineHeightScale,
    this.letterSpacing,
    this.fontFamily,
    this.displayNone,
    this.isMonospace,
    this.listStyleType,
  });

  static const CssStyleRule empty = CssStyleRule();

  CssStyleRule merge(CssStyleRule? other) {
    if (other == null) return this;
    return CssStyleRule(
      fontWeight: other.fontWeight ?? fontWeight,
      fontStyle: other.fontStyle ?? fontStyle,
      textDecoration: other.textDecoration ?? textDecoration,
      isSuperscript: other.isSuperscript ?? isSuperscript,
      isSubscript: other.isSubscript ?? isSubscript,
      isSmallCaps: other.isSmallCaps ?? isSmallCaps,
      textAlign: other.textAlign ?? textAlign,
      marginTop: other.marginTop ?? marginTop,
      marginBottom: other.marginBottom ?? marginBottom,
      marginLeft: other.marginLeft ?? marginLeft,
      marginRight: other.marginRight ?? marginRight,
      textIndent: other.textIndent ?? textIndent,
      fontSizeScale: other.fontSizeScale ?? fontSizeScale,
      lineHeightScale: other.lineHeightScale ?? lineHeightScale,
      letterSpacing: other.letterSpacing ?? letterSpacing,
      fontFamily: other.fontFamily ?? fontFamily,
      displayNone: other.displayNone ?? displayNone,
      isMonospace: other.isMonospace ?? isMonospace,
      listStyleType: other.listStyleType ?? listStyleType,
    );
  }
}

/// Scoped CSS subset parser supporting external stylesheets, `<style>` blocks,
/// and inline `style=""` attributes.
class EpubCssParser {
  final Map<String, CssStyleRule> _rulesBySelector = {};

  EpubCssParser();

  /// Parses raw CSS text and merges its rules into this stylesheet index.
  void addStylesheet(String cssText) {
    final cleaned = cssText
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
        .replaceAll(RegExp(r'@[^{]+\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}'), '');

    final ruleRegex = RegExp(r'([^{}]+)\{([^{}]*)\}');
    for (final match in ruleRegex.allMatches(cleaned)) {
      final rawSelectors = match.group(1)?.trim() ?? '';
      final rawBody = match.group(2)?.trim() ?? '';
      if (rawSelectors.isEmpty || rawBody.isEmpty) continue;

      final parsedRule = parseDeclarations(rawBody);
      for (final sel in rawSelectors.split(',')) {
        final key = _normalizeSelector(sel);
        if (key.isEmpty) continue;
        final existing = _rulesBySelector[key];
        _rulesBySelector[key] =
            existing != null ? existing.merge(parsedRule) : parsedRule;
      }
    }
  }

  /// Resolves the structural CSS rule for [element] given optional inherited properties.
  CssStyleRule resolveElementStyle(
    XmlElement element, {
    CssStyleRule? inherited,
  }) {
    final tag = element.name.local.toLowerCase();
    var resolved = _inheritableOnly(inherited);

    // 1. Built-in semantic HTML defaults
    resolved = resolved.merge(_semanticTagDefaults(tag));

    // 2. Tag selector
    resolved = resolved.merge(_rulesBySelector[tag]);

    // 3. Class selectors (.cls and tag.cls)
    final classAttr = element.getAttribute('class') ?? '';
    if (classAttr.isNotEmpty) {
      for (final cls in classAttr.split(RegExp(r'\s+'))) {
        if (cls.isEmpty) continue;
        final c = cls.toLowerCase();
        resolved = resolved.merge(_rulesBySelector['.$c']);
        resolved = resolved.merge(_rulesBySelector['$tag.$c']);
      }
    }

    // 4. ID selector (#id)
    final idAttr = element.getAttribute('id');
    if (idAttr != null && idAttr.isNotEmpty) {
      resolved = resolved.merge(_rulesBySelector['#${idAttr.toLowerCase()}']);
    }

    // 5. Inline style attribute
    final inlineStyle = element.getAttribute('style');
    if (inlineStyle != null && inlineStyle.isNotEmpty) {
      resolved = resolved.merge(parseDeclarations(inlineStyle));
    }

    // 6. Legacy HTML align attribute
    final alignAttr = element.getAttribute('align')?.toLowerCase();
    if (alignAttr != null) {
      resolved = resolved.merge(CssStyleRule(textAlign: _parseAlign(alignAttr)));
    }

    return resolved;
  }

  static CssStyleRule _inheritableOnly(CssStyleRule? parent) {
    if (parent == null) return CssStyleRule.empty;
    return CssStyleRule(
      fontWeight: parent.fontWeight,
      fontStyle: parent.fontStyle,
      textDecoration: parent.textDecoration,
      isSmallCaps: parent.isSmallCaps,
      textAlign: parent.textAlign,
      fontFamily: parent.fontFamily,
      isMonospace: parent.isMonospace,
      displayNone: parent.displayNone == true ? true : null,
    );
  }

  static CssStyleRule _semanticTagDefaults(String tag) {
    switch (tag) {
      case 'h1':
        return const CssStyleRule(
          fontWeight: FontWeight.bold,
          fontSizeScale: 1.55,
          lineHeightScale: 0.80,
          letterSpacing: -0.45,
          marginTop: 20,
          marginBottom: 12,
          textAlign: TextAlign.left,
        );
      case 'h2':
        return const CssStyleRule(
          fontWeight: FontWeight.bold,
          fontSizeScale: 1.35,
          lineHeightScale: 0.84,
          letterSpacing: -0.30,
          marginTop: 16,
          marginBottom: 10,
          textAlign: TextAlign.left,
        );
      case 'h3':
        return const CssStyleRule(
          fontWeight: FontWeight.bold,
          fontSizeScale: 1.18,
          lineHeightScale: 0.88,
          letterSpacing: -0.15,
          marginTop: 14,
          marginBottom: 8,
          textAlign: TextAlign.left,
        );
      case 'h4':
      case 'h5':
      case 'h6':
        return const CssStyleRule(
          fontWeight: FontWeight.w600,
          fontSizeScale: 1.06,
          lineHeightScale: 0.92,
          marginTop: 12,
          marginBottom: 6,
          textAlign: TextAlign.left,
        );
      case 'b':
      case 'strong':
        return const CssStyleRule(fontWeight: FontWeight.bold);
      case 'i':
      case 'em':
      case 'cite':
      case 'var':
        return const CssStyleRule(fontStyle: FontStyle.italic);
      case 'u':
      case 'ins':
        return const CssStyleRule(textDecoration: TextDecoration.underline);
      case 's':
      case 'del':
      case 'strike':
        return const CssStyleRule(textDecoration: TextDecoration.lineThrough);
      case 'sup':
        return const CssStyleRule(isSuperscript: true, fontSizeScale: 0.72);
      case 'sub':
        return const CssStyleRule(isSubscript: true, fontSizeScale: 0.72);
      case 'small':
        return const CssStyleRule(fontSizeScale: 0.85);
      case 'code':
      case 'tt':
      case 'kbd':
      case 'samp':
        return const CssStyleRule(isMonospace: true, fontSizeScale: 0.92);
      case 'pre':
        return const CssStyleRule(
          isMonospace: true,
          fontSizeScale: 0.9,
          textAlign: TextAlign.left,
          marginTop: 10,
          marginBottom: 10,
        );
      case 'blockquote':
        return const CssStyleRule(
          marginLeft: 20,
          marginRight: 12,
          marginTop: 10,
          marginBottom: 10,
          fontStyle: FontStyle.italic,
        );
      case 'center':
        return const CssStyleRule(textAlign: TextAlign.center);
      case 'script':
      case 'style':
      case 'head':
        return const CssStyleRule(displayNone: true);
      default:
        return CssStyleRule.empty;
    }
  }

  /// Parses semicolon-delimited CSS declarations (`prop: value; ...`).
  static CssStyleRule parseDeclarations(String rawBody) {
    FontWeight? fontWeight;
    FontStyle? fontStyle;
    TextDecoration? textDecoration;
    bool? isSuperscript;
    bool? isSubscript;
    bool? isSmallCaps;
    TextAlign? textAlign;
    double? marginTop;
    double? marginBottom;
    double? marginLeft;
    double? marginRight;
    double? textIndent;
    double? fontSizeScale;
    String? fontFamily;
    bool? displayNone;
    bool? isMonospace;
    String? listStyleType;

    for (final decl in rawBody.split(';')) {
      final colonIdx = decl.indexOf(':');
      if (colonIdx <= 0) continue;
      final prop = decl.substring(0, colonIdx).trim().toLowerCase();
      final val = decl
          .substring(colonIdx + 1)
          .replaceAll('!important', '')
          .trim();
      final lowerVal = val.toLowerCase();
      if (lowerVal.isEmpty) continue;

      switch (prop) {
        case 'display':
          if (lowerVal == 'none') displayNone = true;
          break;
        case 'visibility':
          if (lowerVal == 'hidden') displayNone = true;
          break;
        case 'font-weight':
          fontWeight = _parseWeight(lowerVal);
          break;
        case 'font-style':
          if (lowerVal == 'italic' || lowerVal == 'oblique') {
            fontStyle = FontStyle.italic;
          } else if (lowerVal == 'normal') {
            fontStyle = FontStyle.normal;
          }
          break;
        case 'text-decoration':
        case 'text-decoration-line':
          if (lowerVal.contains('underline')) {
            textDecoration = TextDecoration.underline;
          } else if (lowerVal.contains('line-through')) {
            textDecoration = TextDecoration.lineThrough;
          } else if (lowerVal == 'none') {
            textDecoration = TextDecoration.none;
          }
          break;
        case 'vertical-align':
          if (lowerVal == 'super' || lowerVal == 'top') {
            isSuperscript = true;
          } else if (lowerVal == 'sub' || lowerVal == 'bottom') {
            isSubscript = true;
          }
          break;
        case 'font-variant':
        case 'font-variant-caps':
          if (lowerVal.contains('small-caps')) {
            isSmallCaps = true;
          }
          break;
        case 'text-align':
          textAlign = _parseAlign(lowerVal);
          break;
        case 'font-size':
          fontSizeScale = _parseFontSizeScale(lowerVal);
          break;
        case 'font-family':
          fontFamily = val;
          if (lowerVal.contains('monospace') || lowerVal.contains('courier')) {
            isMonospace = true;
          }
          break;
        case 'text-indent':
          textIndent = _parseLengthPx(lowerVal);
          break;
        case 'margin-top':
        case 'padding-top':
          marginTop = _parseLengthPx(lowerVal);
          break;
        case 'margin-bottom':
        case 'padding-bottom':
          marginBottom = _parseLengthPx(lowerVal);
          break;
        case 'margin-left':
        case 'padding-left':
          marginLeft = _parseLengthPx(lowerVal);
          break;
        case 'margin-right':
        case 'padding-right':
          marginRight = _parseLengthPx(lowerVal);
          break;
        case 'margin':
          final parts = lowerVal.split(RegExp(r'\s+'));
          if (parts.length == 1) {
            final v = _parseLengthPx(parts[0]);
            marginTop = v;
            marginBottom = v;
            marginLeft = v;
            marginRight = v;
          } else if (parts.length == 2) {
            final tb = _parseLengthPx(parts[0]);
            final lr = _parseLengthPx(parts[1]);
            marginTop = tb;
            marginBottom = tb;
            marginLeft = lr;
            marginRight = lr;
          } else if (parts.length >= 4) {
            marginTop = _parseLengthPx(parts[0]);
            marginRight = _parseLengthPx(parts[1]);
            marginBottom = _parseLengthPx(parts[2]);
            marginLeft = _parseLengthPx(parts[3]);
          }
          break;
        case 'list-style-type':
          listStyleType = lowerVal;
          break;
      }
    }

    return CssStyleRule(
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      textDecoration: textDecoration,
      isSuperscript: isSuperscript,
      isSubscript: isSubscript,
      isSmallCaps: isSmallCaps,
      textAlign: textAlign,
      marginTop: marginTop,
      marginBottom: marginBottom,
      marginLeft: marginLeft,
      marginRight: marginRight,
      textIndent: textIndent,
      fontSizeScale: fontSizeScale,
      fontFamily: fontFamily,
      displayNone: displayNone,
      isMonospace: isMonospace,
      listStyleType: listStyleType,
    );
  }

  static String _normalizeSelector(String raw) {
    final s = raw.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    // Strip pseudo-classes/pseudo-elements (e.g. p:first-child -> p)
    return s.split(':').first.trim();
  }

  static FontWeight? _parseWeight(String val) {
    if (val == 'bold' || val == 'bolder') return FontWeight.bold;
    if (val == 'normal' || val == 'lighter') return FontWeight.normal;
    final numVal = int.tryParse(val);
    if (numVal == null) return null;
    if (numVal >= 700) return FontWeight.w700;
    if (numVal >= 600) return FontWeight.w600;
    if (numVal >= 500) return FontWeight.w500;
    if (numVal <= 300) return FontWeight.w300;
    return FontWeight.w400;
  }

  static TextAlign? _parseAlign(String val) {
    switch (val) {
      case 'left':
      case 'start':
        return TextAlign.left;
      case 'right':
      case 'end':
        return TextAlign.right;
      case 'center':
        return TextAlign.center;
      case 'justify':
        return TextAlign.justify;
      default:
        return null;
    }
  }

  static double? _parseFontSizeScale(String val) {
    if (val.endsWith('em')) {
      final n = double.tryParse(val.substring(0, val.length - 2));
      return n?.clamp(0.5, 2.8);
    }
    if (val.endsWith('%')) {
      final n = double.tryParse(val.substring(0, val.length - 1));
      return n != null ? (n / 100.0).clamp(0.5, 2.8) : null;
    }
    switch (val) {
      case 'xx-small':
        return 0.65;
      case 'x-small':
      case 'smaller':
        return 0.8;
      case 'small':
        return 0.88;
      case 'medium':
        return 1.0;
      case 'large':
      case 'larger':
        return 1.18;
      case 'x-large':
        return 1.38;
      case 'xx-large':
        return 1.6;
      default:
        return null;
    }
  }

  static double? _parseLengthPx(String val) {
    if (val == '0' || val == 'auto') return 0.0;
    if (val.endsWith('em') || val.endsWith('rem')) {
      final n = double.tryParse(val.replaceAll(RegExp(r'r?em$'), ''));
      return n != null ? (n * 16.0).clamp(-48.0, 96.0) : null;
    }
    if (val.endsWith('px')) {
      final n = double.tryParse(val.substring(0, val.length - 2));
      return n?.clamp(-48.0, 96.0);
    }
    if (val.endsWith('pt')) {
      final n = double.tryParse(val.substring(0, val.length - 2));
      return n != null ? (n * 1.33).clamp(-48.0, 96.0) : null;
    }
    if (val.endsWith('%')) {
      final n = double.tryParse(val.substring(0, val.length - 1));
      return n != null ? (n * 3.2).clamp(-48.0, 96.0) : null;
    }
    return null;
  }
}
