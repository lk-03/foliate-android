import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../theme/theme.dart';
import 'dictionary_lookup_sheet.dart';
import 'quote_card_generator_sheet.dart';
import 'reader_hud_controls.dart';

// Reusable UI helpers
Widget _buildSectionHeader(
  BuildContext context,
  String title,
  FoliateThemeColors colors,
) {
  return Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      title,
      style: FoliateTypography.of(context).meta.copyWith(
        fontWeight: FontWeight.w600,
        color: colors.textSecondary,
      ),
    ),
  );
}

Widget _buildCard({
  required List<Widget> children,
  required FoliateThemeColors colors,
}) {
  return Material(
    color: colors.surfaceCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: colors.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );
}

Widget _buildStepper({
  required BuildContext context,
  required String label,
  required String valueText,
  required VoidCallback? onDecrement,
  required VoidCallback? onIncrement,
  required FoliateThemeColors colors,
}) {
  final typo = FoliateTypography.of(context);
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: typo.body.copyWith(color: colors.textPrimary)),
        Container(
          decoration: BoxDecoration(
            color: colors.inputBackground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.remove_rounded, size: 18),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Decrease $label',
                onPressed: onDecrement,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  valueText,
                  style: typo.body.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    color: colors.textPrimary,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_rounded, size: 18),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Increase $label',
                onPressed: onIncrement,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Unified progressive Appearance, Typography & Reading Flow bottom sheet.
class ReaderAppearanceSheet extends StatefulWidget {
  final ReaderSettings settings;
  final ValueChanged<ReaderSettings> onSettingsChanged;
  final String title;
  final Future<ReaderSettings> Function()? onResetToDefaults;
  final String? sampleExcerpt;
  final Color? accentColor;
  final double brightness;
  final ValueChanged<double>? onBrightnessChanged;
  final VoidCallback? onStartTts;

  const ReaderAppearanceSheet({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.title = 'Appearance',
    this.onResetToDefaults,
    this.sampleExcerpt,
    this.accentColor,
    this.brightness = 1.0,
    this.onBrightnessChanged,
    this.onStartTts,
  });

  @override
  State<ReaderAppearanceSheet> createState() => _ReaderAppearanceSheetState();
}

class _ReaderAppearanceSheetState extends State<ReaderAppearanceSheet> {
  late ReaderSettings _current;
  late double _brightness;
  bool _isFontListExpanded = false;

  @override
  void initState() {
    super.initState();
    _current = widget.settings;
    _brightness = widget.brightness;
  }

  void _update(ReaderSettings newSettings) {
    setState(() => _current = newSettings);
    widget.onSettingsChanged(newSettings);
  }

  static const List<({String id, String label, String? flutterFamily})>
      _availableFonts = [
    (id: 'publisher', label: 'Original', flutterFamily: null),
    (id: 'serif', label: 'Noto Serif', flutterFamily: 'Noto Serif'),
    (id: 'literata', label: 'Literata', flutterFamily: 'Literata'),
    (id: 'ebgaramond', label: 'EB Garamond', flutterFamily: 'EB Garamond'),
    (id: 'newsreader', label: 'Newsreader', flutterFamily: 'Newsreader'),
    (id: 'lora', label: 'Lora', flutterFamily: 'Lora'),
    (id: 'sourceserif4', label: 'Source Serif 4', flutterFamily: 'Source Serif 4'),
    (id: 'bitter', label: 'Bitter', flutterFamily: 'Bitter'),
    (id: 'sans', label: 'Inter', flutterFamily: 'Inter'),
    (id: 'monospace', label: 'Monospace', flutterFamily: 'monospace'),
  ];

  String get _currentFontLabel {
    for (final f in _availableFonts) {
      if (f.id == _current.fontFamily) return f.label;
    }
    return 'Noto Serif';
  }

  String? get _currentFlutterFamily {
    for (final f in _availableFonts) {
      if (f.id == _current.fontFamily) return f.flutterFamily;
    }
    return 'Noto Serif';
  }

  bool _isThemeSelected(ReaderThemeOption opt) {
    if (opt.mode == _current.theme) return true;
    if (_current.theme == ReaderThemeMode.defaultTheme) {
      return _current.isDarkMode
          ? opt.mode == ReaderThemeMode.night
          : opt.mode == ReaderThemeMode.day;
    }
    if (_current.theme == ReaderThemeMode.solarized &&
        opt.mode == ReaderThemeMode.sepia) {
      return true;
    }
    if ((_current.theme == ReaderThemeMode.gray ||
            _current.theme == ReaderThemeMode.gruvbox ||
            _current.theme == ReaderThemeMode.nord) &&
        opt.mode == ReaderThemeMode.night) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final activeColor = widget.accentColor ??
        AdwaitaColors.getThemeAccent(_current.theme.id, _current.isDarkMode);
    final previewBg =
        AdwaitaColors.getReaderBgColor(_current.theme.id, _current.isDarkMode);
    final previewText =
        AdwaitaColors.getReaderFgColor(_current.theme.id, _current.isDarkMode);

    final previewTextAlign = _current.fullJustification
        ? TextAlign.justify
        : (_current.textAlign == 'center'
            ? TextAlign.center
            : (_current.textAlign == 'right' ? TextAlign.right : TextAlign.left));

    final excerptText = widget.sampleExcerpt ??
        'He sighed. \u201cBel, you have known your whole life that you cannot remain in Tyre.\u201d';

    final marginPct = ((_current.margin * 100).round()).clamp(4, 16);

    return Container(
      decoration: BoxDecoration(
        color: colors.windowBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: colors.border),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.84,
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag Handle
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 4),
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // Header Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 22),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Text(
                    widget.title,
                    style: typo.sectionTitle.copyWith(color: colors.textPrimary),
                  ),
                  IconButton(
                    icon: const Icon(Icons.check_rounded, size: 22),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Done',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Scrollable progressive body
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Live Text Preview
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: previewBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        children: [
                          Text(
                            'Aa',
                            style: TextStyle(
                              fontSize: 22,
                              fontFamily: _currentFlutterFamily,
                              fontWeight: _current.fontWeight >= 600
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: previewText,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 160),
                              style: TextStyle(
                                fontSize: 14,
                                fontFamily: _currentFlutterFamily,
                                fontWeight: _current.fontWeight >= 600
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                                height: _current.lineHeight,
                                color: previewText,
                              ),
                              textAlign: previewTextAlign,
                              child: Text(
                                excerptText,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 2. Reading Theme Swatches (4 Curated Surfaces)
                    _buildSectionHeader(context, 'Reading Theme', colors),
                    Row(
                      children: [
                        for (int i = 0; i < kReaderThemeOptions.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: _buildThemeSwatch(
                              opt: kReaderThemeOptions[i],
                              isSelected: _isThemeSelected(kReaderThemeOptions[i]),
                              activeColor: activeColor,
                              colors: colors,
                              typo: typo,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 3. Quick Row: Dotted Font Size Stepper + Listen/Audio + Brightness
                    Row(
                      children: [
                        Expanded(
                          child: DottedFontSizeStepper(
                            currentFontSize: _current.fontSize,
                            onFontSizeChanged: (size) =>
                                _update(_current.copyWith(fontSize: size)),
                            accentColor: activeColor,
                          ),
                        ),
                        if (widget.onStartTts != null) ...[
                          const SizedBox(width: 8),
                          Material(
                            color: colors.inputBackground,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: colors.border),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.of(context).pop();
                                widget.onStartTts!();
                              },
                              child: SizedBox(
                                width: 52,
                                height: 52,
                                child: Tooltip(
                                  message: 'Listen aloud',
                                  child: Icon(
                                    Icons.headphones_rounded,
                                    size: 22,
                                    color: activeColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (widget.onBrightnessChanged != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: colors.inputBackground,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.brightness_low_rounded,
                                size: 18, color: colors.textMuted),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 7),
                                  overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 16),
                                  activeTrackColor: activeColor,
                                  inactiveTrackColor: colors.border,
                                  thumbColor: activeColor,
                                ),
                                child: Slider(
                                  value: _brightness,
                                  min: 0.2,
                                  max: 1.0,
                                  onChanged: (val) {
                                    setState(() => _brightness = val);
                                    widget.onBrightnessChanged!(val);
                                  },
                                ),
                              ),
                            ),
                            Icon(Icons.brightness_high_rounded,
                                size: 18, color: colors.textPrimary),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),

                    // 4. Typography & Spacing Section
                    _buildSectionHeader(context, 'Typography & Spacing', colors),
                    _buildCard(
                      colors: colors,
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          leading: Text(
                            'Aa',
                            style: typo.sectionTitle
                                .copyWith(color: colors.textPrimary),
                          ),
                          title: Text('Font',
                              style:
                                  typo.body.copyWith(color: colors.textPrimary)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _currentFontLabel,
                                style: typo.body.copyWith(
                                  color: colors.textSecondary,
                                  fontFamily: _currentFlutterFamily,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _isFontListExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_right_rounded,
                                size: 20,
                                color: colors.textMuted,
                              ),
                            ],
                          ),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() =>
                                _isFontListExpanded = !_isFontListExpanded);
                          },
                        ),
                        if (_isFontListExpanded) ...[
                          Divider(color: colors.border, height: 1),
                          Container(
                            color: colors.surfaceCard,
                            child: Column(
                              children: _availableFonts.map((f) {
                                final isSelected = f.id == _current.fontFamily;
                                return InkWell(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _update(_current.copyWith(fontFamily: f.id));
                                  },
                                  child: Container(
                                    constraints:
                                        const BoxConstraints(minHeight: 48),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 20, vertical: 12),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          f.label,
                                          style: typo.body.copyWith(
                                            fontFamily: f.flutterFamily,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: isSelected
                                                ? activeColor
                                                : colors.textPrimary,
                                          ),
                                        ),
                                        if (isSelected)
                                          Icon(
                                            Icons.check_rounded,
                                            size: 18,
                                            color: activeColor,
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                        Divider(color: colors.border, height: 1),
                        _buildStepper(
                          context: context,
                          label: 'Side Margins',
                          valueText: '$marginPct%',
                          onDecrement: marginPct > 4
                              ? () => _update(_current.copyWith(
                                    margin: double.parse(
                                      ((marginPct - 2).clamp(4, 16) / 100.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ))
                              : null,
                          onIncrement: marginPct < 16
                              ? () => _update(_current.copyWith(
                                    margin: double.parse(
                                      ((marginPct + 2).clamp(4, 16) / 100.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ))
                              : null,
                          colors: colors,
                        ),
                        Divider(color: colors.border, height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Line Spacing',
                                  style: typo.body
                                      .copyWith(color: colors.textPrimary)),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [1.2, 1.4, 1.6, 1.8, 2.0].map((lh) {
                                  final isLh =
                                      (_current.lineHeight - lh).abs() < 0.08;
                                  return _buildChoiceChip(
                                    context: context,
                                    label: '${lh}x',
                                    isSelected: isLh,
                                    onSelected: () => _update(
                                        _current.copyWith(lineHeight: lh)),
                                    colors: colors,
                                    activeColor: activeColor,
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        Divider(color: colors.border, height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Alignment',
                                  style: typo.body
                                      .copyWith(color: colors.textPrimary)),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildAlignIconButton(
                                    icon: Icons.format_align_justify_rounded,
                                    tooltip: 'Justify',
                                    isSelected: _current.fullJustification,
                                    onTap: () => _update(_current.copyWith(
                                      fullJustification: true,
                                      textAlign: 'justify',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildAlignIconButton(
                                    icon: Icons.format_align_left_rounded,
                                    tooltip: 'Left Align',
                                    isSelected: !_current.fullJustification &&
                                        _current.textAlign != 'center',
                                    onTap: () => _update(_current.copyWith(
                                      fullJustification: false,
                                      textAlign: 'left',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  const SizedBox(width: 8),
                                  _buildAlignIconButton(
                                    icon: Icons.format_align_center_rounded,
                                    tooltip: 'Center Align',
                                    isSelected: !_current.fullJustification &&
                                        _current.textAlign == 'center',
                                    onTap: () => _update(_current.copyWith(
                                      fullJustification: false,
                                      textAlign: 'center',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Bold Text',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          value: _current.fontWeight >= 600,
                          activeThumbColor: activeColor,
                          onChanged: (val) => _update(
                              _current.copyWith(fontWeight: val ? 700 : 400)),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Override Publisher Font',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          subtitle: Text(
                            'Apply selected font to all book chapters',
                            style: typo.meta.copyWith(color: colors.textMuted),
                          ),
                          value: _current.overridePublisherFont,
                          activeThumbColor: activeColor,
                          onChanged: (val) => _update(
                              _current.copyWith(overridePublisherFont: val)),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Hyphenation',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          value: _current.hyphenation,
                          activeThumbColor: activeColor,
                          onChanged: (val) =>
                              _update(_current.copyWith(hyphenation: val)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // 5. Reading Flow Section
                    _buildSectionHeader(context, 'Reading Flow', colors),
                    _buildCard(
                      colors: colors,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Page Transition',
                                  style: typo.body
                                      .copyWith(color: colors.textPrimary)),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Slide',
                                    isSelected: _current.pageAnimationMode ==
                                            PageAnimationMode.slide &&
                                        _current.pageFlipping != 'vertical',
                                    onSelected: () => _update(_current.copyWith(
                                      pageAnimationMode:
                                          PageAnimationMode.slide,
                                      pageFlipping: 'horizontal',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Fade',
                                    isSelected: _current.pageAnimationMode ==
                                            PageAnimationMode.fade &&
                                        _current.pageFlipping != 'vertical',
                                    onSelected: () => _update(_current.copyWith(
                                      pageAnimationMode: PageAnimationMode.fade,
                                      pageFlipping: 'horizontal',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Scroll',
                                    isSelected: _current.pageAnimationMode ==
                                            PageAnimationMode.scroll ||
                                        _current.pageFlipping == 'vertical',
                                    onSelected: () => _update(_current.copyWith(
                                      pageAnimationMode:
                                          PageAnimationMode.scroll,
                                      pageFlipping: 'vertical',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Instant',
                                    isSelected: _current.pageAnimationMode ==
                                            PageAnimationMode.none &&
                                        _current.pageFlipping != 'vertical',
                                    onSelected: () => _update(_current.copyWith(
                                      pageAnimationMode: PageAnimationMode.none,
                                      pageFlipping: 'horizontal',
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Two Columns (Landscape)',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          value: _current.twoPagesLandscape,
                          activeThumbColor: activeColor,
                          onChanged: (val) => _update(
                              _current.copyWith(twoPagesLandscape: val)),
                        ),
                        Divider(color: colors.border, height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Progress Indicator Location',
                                  style: typo.body
                                      .copyWith(color: colors.textPrimary)),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Bottom Center',
                                    isSelected:
                                        _current.progressDisplayLocation ==
                                            ProgressDisplayLocation
                                                .bottomCenter,
                                    onSelected: () => _update(_current.copyWith(
                                      progressDisplayLocation:
                                          ProgressDisplayLocation.bottomCenter,
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Top Center',
                                    isSelected:
                                        _current.progressDisplayLocation ==
                                            ProgressDisplayLocation.topCenter,
                                    onSelected: () => _update(_current.copyWith(
                                      progressDisplayLocation:
                                          ProgressDisplayLocation.topCenter,
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Bottom Left',
                                    isSelected:
                                        _current.progressDisplayLocation ==
                                            ProgressDisplayLocation.bottomLeft,
                                    onSelected: () => _update(_current.copyWith(
                                      progressDisplayLocation:
                                          ProgressDisplayLocation.bottomLeft,
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Bottom Right',
                                    isSelected:
                                        _current.progressDisplayLocation ==
                                            ProgressDisplayLocation.bottomRight,
                                    onSelected: () => _update(_current.copyWith(
                                      progressDisplayLocation:
                                          ProgressDisplayLocation.bottomRight,
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                  _buildChoiceChip(
                                    context: context,
                                    label: 'Hidden',
                                    isSelected:
                                        _current.progressDisplayLocation ==
                                            ProgressDisplayLocation.hidden,
                                    onSelected: () => _update(_current.copyWith(
                                      progressDisplayLocation:
                                          ProgressDisplayLocation.hidden,
                                    )),
                                    colors: colors,
                                    activeColor: activeColor,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Keep Screen Awake',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          value: _current.stayAwake,
                          activeThumbColor: activeColor,
                          onChanged: (val) =>
                              _update(_current.copyWith(stayAwake: val)),
                        ),
                        Divider(color: colors.border, height: 1),
                        SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text('Page Scrubber Slider',
                              style: typo.body
                                  .copyWith(color: colors.textPrimary)),
                          subtitle: Text(
                            'Show chapter scrubber when controls are open',
                            style: typo.meta.copyWith(color: colors.textMuted),
                          ),
                          value: _current.showPageSlider,
                          activeThumbColor: activeColor,
                          onChanged: (val) => _update(_current.copyWith(
                            showPageSlider: val,
                            showPageSliderExplicit: true,
                          )),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Reset
                    Center(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        icon: const Icon(Icons.refresh_rounded,
                            size: 18, color: AdwaitaColors.libadwaitaRed),
                        label: Text(
                          widget.onResetToDefaults != null
                              ? 'Reset to Default Settings'
                              : 'Reset Typography',
                          style: typo.body.copyWith(
                            color: AdwaitaColors.libadwaitaRed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: () async {
                          HapticFeedback.mediumImpact();
                          if (widget.onResetToDefaults != null) {
                            final restored = await widget.onResetToDefaults!();
                            if (mounted) {
                              setState(() => _current = restored);
                            }
                            return;
                          }
                          _update(_current.copyWith(
                            fontSize: 16.0,
                            fontFamily: 'serif',
                            lineHeight: 1.50,
                            margin: 0.08,
                            fullJustification: true,
                            fontWeight: 400,
                            overridePublisherFont: true,
                            textAlign: 'justify',
                          ));
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeSwatch({
    required ReaderThemeOption opt,
    required bool isSelected,
    required Color activeColor,
    required FoliateThemeColors colors,
    required FoliateTypography typo,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        _update(_current.copyWith(theme: opt.mode, isDarkMode: opt.isDark));
      },
      child: Container(
        height: 68,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(
          color: opt.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? activeColor : colors.border,
            width: isSelected ? 2.5 : 1.0,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Aa',
              style: typo.sectionTitle.copyWith(
                color: opt.text,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              opt.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.meta.copyWith(
                color: opt.text,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChoiceChip({
    required BuildContext context,
    required String label,
    required bool isSelected,
    required VoidCallback onSelected,
    required FoliateThemeColors colors,
    required Color activeColor,
  }) {
    final onActiveColor =
        ThemeData.estimateBrightnessForColor(activeColor) == Brightness.dark
            ? Colors.white
            : Colors.black;
    return ChoiceChip(
      label: Text(
        label,
        style: FoliateTypography.of(context).meta.copyWith(
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? onActiveColor : colors.textPrimary,
        ),
      ),
      selected: isSelected,
      selectedColor: activeColor,
      backgroundColor: colors.inputBackground,
      side: BorderSide(
        color: isSelected ? activeColor : colors.border,
        width: 1,
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: (_) => onSelected(),
    );
  }

  Widget _buildAlignIconButton({
    required IconData icon,
    required String tooltip,
    required bool isSelected,
    required VoidCallback onTap,
    required FoliateThemeColors colors,
    required Color activeColor,
  }) {
    return Material(
      color: isSelected
          ? activeColor.withValues(alpha: 0.16)
          : colors.inputBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: isSelected ? activeColor : colors.border,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              icon,
              size: 20,
              color: isSelected ? activeColor : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Slide-up Hierarchical Table of Contents & Bookmarks Sheet
class ReaderTOCSheet extends StatefulWidget {
  final List<TOCItem> toc;
  final List<Bookmark> bookmarks;
  final ValueChanged<String> onChapterSelected;
  final ValueChanged<Bookmark>? onDeleteBookmark;
  final Book? book;
  final ReadingLocation? currentLocation;
  final Color? accentColor;
  final PageNumberSource pageNumberSource;
  final ValueChanged<PageNumberSource>? onPageNumberSourceChanged;

  const ReaderTOCSheet({
    super.key,
    required this.toc,
    this.bookmarks = const [],
    required this.onChapterSelected,
    this.onDeleteBookmark,
    this.book,
    this.currentLocation,
    this.accentColor,
    this.pageNumberSource = PageNumberSource.digitalBook,
    this.onPageNumberSourceChanged,
  });

  @override
  State<ReaderTOCSheet> createState() => _ReaderTOCSheetState();
}

class _ReaderTOCSheetState extends State<ReaderTOCSheet> {
  int _selectedTab = 0; // 0: Contents, 1: Bookmarks
  late PageNumberSource _pageNumberSource;

  @override
  void initState() {
    super.initState();
    _pageNumberSource = widget.pageNumberSource;
  }

  @override
  void didUpdateWidget(covariant ReaderTOCSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageNumberSource != widget.pageNumberSource) {
      _pageNumberSource = widget.pageNumberSource;
    }
  }

  int _countAllItems(List<TOCItem> items) {
    var count = 0;
    for (final it in items) {
      count++;
      if (it.subitems.isNotEmpty) count += _countAllItems(it.subitems);
    }
    return count;
  }

  int? _resolvePageNumber(TOCItem item, int index, int totalItems) {
    final explicitPage = item.getPageNumber(_pageNumberSource);
    if (explicitPage != null && explicitPage > 0) {
      return explicitPage;
    }
    final totalPages = widget.currentLocation?.totalLocations ?? 0;
    if (totalPages > 0 && totalItems > 0) {
      final frac = (index + 1) / totalItems;
      return (frac * totalPages).round().clamp(1, totalPages);
    }
    return null;
  }

  bool _isItemActive(TOCItem item, int? pageNum, TOCItem? nextItem, int? nextItemPageNum) {
    final curChap = widget.currentLocation?.sectionTitle?.trim().toLowerCase();
    if (curChap != null && curChap.isNotEmpty && curChap == item.label.trim().toLowerCase()) {
      return true;
    }
    final curPage = widget.currentLocation?.currentLocation;
    final itemDigital = item.digitalPageNumber ?? pageNum;
    final nextDigital = nextItem?.digitalPageNumber ?? nextItemPageNum;
    if (curPage != null && itemDigital != null) {
      if (nextDigital != null && nextDigital > itemDigital) {
        return curPage >= itemDigital && curPage < nextDigital;
      } else {
        return curPage >= itemDigital;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final activeColor = widget.accentColor ?? AdwaitaColors.terracottaDark;
    final totalItems = _countAllItems(widget.toc);

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: colors.headerBar.withValues(alpha: 0.98),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: colors.border.withValues(alpha: 0.8),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 20,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Material(
            color: Colors.transparent,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: colors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Header with Book Thumbnail, Title, and Close Button
                  if (widget.book != null) ...[
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            width: 32,
                            height: 44,
                            decoration: BoxDecoration(
                              color: colors.inputBackground,
                              border: Border.all(color: colors.border),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: (widget.book!.coverUri != null &&
                                    File(widget.book!.coverUri!).existsSync())
                                ? Image.file(
                                    File(widget.book!.coverUri!),
                                    fit: BoxFit.cover,
                                  )
                                : Icon(Icons.menu_book_rounded,
                                    size: 18, color: colors.textMuted),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.book!.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              if (widget.book!.author.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  widget.book!.author,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.inputBackground,
                              border: Border.all(color: colors.border),
                            ),
                            child: Icon(Icons.close_rounded,
                                size: 16, color: colors.textPrimary),
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Segmented Header Bar
                  Row(
                    children: [
                      _buildTabButton('Contents', 0, colors, activeColor),
                      const SizedBox(width: 8),
                      _buildTabButton(
                        'Bookmarks (${widget.bookmarks.length})',
                        1,
                        colors,
                        activeColor,
                      ),
                      const Spacer(),
                      if (_selectedTab == 0)
                        _buildPageNumberMenu(colors, activeColor),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Expanded(
                    child: _selectedTab == 0
                        ? (widget.toc.isEmpty
                            ? Center(
                                child: Text(
                                  'No chapters found',
                                  style: TextStyle(color: colors.textMuted),
                                ),
                              )
                            : ListView(
                                controller: scrollController,
                                children: _buildTOCList(
                                  widget.toc,
                                  colors,
                                  activeColor,
                                  context,
                                  totalItems,
                                  [0],
                                ),
                              ))
                        : (widget.bookmarks.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24.0),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.bookmark_border_rounded,
                                        size: 40,
                                        color: colors.textMuted,
                                      ),
                                      const SizedBox(height: 12),
                                      const Text(
                                        'No Bookmarks Yet',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Tap the top-right ribbon while reading to bookmark any page.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView.separated(
                                controller: scrollController,
                                itemCount: widget.bookmarks.length,
                                separatorBuilder: (_, _) =>
                                    Divider(color: colors.border, height: 1),
                                itemBuilder: (context, index) {
                                  final b = widget.bookmarks[index];
                                  return ListTile(
                                    leading: const Icon(
                                      Icons.bookmark_rounded,
                                      color: Color(0xFFE01B24),
                                      size: 22,
                                    ),
                                    title: Text(
                                      b.chapterTitle ?? 'Page ${b.pageNumber ?? 1}',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${b.percentage.round()}% through book',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                    trailing: widget.onDeleteBookmark != null
                                        ? IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 18),
                                            tooltip: 'Delete Bookmark',
                                            onPressed: () {
                                              widget.onDeleteBookmark!(b);
                                              setState(() {});
                                            },
                                          )
                                        : null,
                                    onTap: () {
                                      widget.onChapterSelected(b.cfi);
                                      Navigator.of(context).pop();
                                    },
                                  );
                                },
                              )),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPageNumberMenu(FoliateThemeColors colors, Color activeColor) {
    return Theme(
      data: Theme.of(context).copyWith(
        popupMenuTheme: PopupMenuThemeData(
          color: colors.surfaceCard,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border.withValues(alpha: 0.8)),
          ),
          elevation: 8,
        ),
      ),
      child: PopupMenuButton<PageNumberSource>(
        tooltip: 'Page numbers',
        offset: const Offset(0, 36),
        padding: EdgeInsets.zero,
        onSelected: (source) {
          HapticFeedback.selectionClick();
          setState(() => _pageNumberSource = source);
          widget.onPageNumberSourceChanged?.call(source);
        },
        itemBuilder: (context) => [
          PopupMenuItem<PageNumberSource>(
            enabled: false,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Page Numbers',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colors.textMuted,
                letterSpacing: 0.2,
              ),
            ),
          ),
          const PopupMenuDivider(height: 1),
          PopupMenuItem<PageNumberSource>(
            value: PageNumberSource.digitalBook,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: _pageNumberSource == PageNumberSource.digitalBook
                      ? Icon(Icons.check_rounded, size: 18, color: activeColor)
                      : null,
                ),
                const SizedBox(width: 8),
                Text(
                  'Digital Book',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: _pageNumberSource == PageNumberSource.digitalBook
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem<PageNumberSource>(
            value: PageNumberSource.printEdition,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: _pageNumberSource == PageNumberSource.printEdition
                      ? Icon(Icons.check_rounded, size: 18, color: activeColor)
                      : null,
                ),
                const SizedBox(width: 8),
                Text(
                  'Print Edition',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: _pageNumberSource == PageNumberSource.printEdition
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: colors.inputBackground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _pageNumberSource.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabButton(
    String title,
    int tabIndex,
    FoliateThemeColors colors,
    Color activeColor,
  ) {
    final isSelected = _selectedTab == tabIndex;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _selectedTab = tabIndex);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? activeColor : colors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? colors.textPrimary : colors.textMuted,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTOCList(
    List<TOCItem> items,
    FoliateThemeColors colors,
    Color activeColor,
    BuildContext context,
    int totalItems,
    List<int> itemCounter,
  ) {
    final list = <Widget>[];
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final currentIndex = itemCounter[0]++;
      final pageNum = _resolvePageNumber(item, currentIndex, totalItems);
      TOCItem? nextItem;
      int? nextItemPageNum;
      if (i + 1 < items.length) {
        nextItem = items[i + 1];
        nextItemPageNum = _resolvePageNumber(nextItem, currentIndex + 1, totalItems);
      }
      final isActive = _isItemActive(item, pageNum, nextItem, nextItemPageNum);

      list.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Material(
            color: isActive ? activeColor.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.only(
                left: 12.0 + (item.depth * 14.0),
                right: 14.0,
              ),
            title: Text(
              item.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isActive
                    ? FontWeight.w700
                    : (item.depth == 0 ? FontWeight.w600 : FontWeight.w400),
                color: isActive ? activeColor : colors.textPrimary,
              ),
            ),
            trailing: pageNum != null
                ? Text(
                    '$pageNum',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                      color: isActive ? activeColor : colors.textMuted,
                    ),
                  )
                : null,
            onTap: () {
              if (item.href != null) {
                widget.onChapterSelected(item.href!);
                Navigator.of(context).pop();
              }
            },
          ),
        ),
      ));
      if (item.subitems.isNotEmpty) {
        list.addAll(_buildTOCList(
          item.subitems,
          colors,
          activeColor,
          context,
          totalItems,
          itemCounter,
        ));
      }
    }
    return list;
  }
}

/// In-book Search Sheet with live streaming results, chapter grouping, and bold excerpts
class ReaderSearchSheet extends StatefulWidget {
  final String initialQuery;
  final bool initialMatchCase;
  final ValueNotifier<List<SearchSection>> sectionsNotifier;
  final ValueNotifier<bool> isSearchingNotifier;
  final ValueNotifier<int> totalMatchesNotifier;
  final void Function(String query, bool matchCase) onSearch;
  final VoidCallback onClear;
  final void Function(SearchResultItem match, int globalIndex) onSelectMatch;

  const ReaderSearchSheet({
    super.key,
    this.initialQuery = '',
    this.initialMatchCase = false,
    required this.sectionsNotifier,
    required this.isSearchingNotifier,
    required this.totalMatchesNotifier,
    required this.onSearch,
    required this.onClear,
    required this.onSelectMatch,
  });

  @override
  State<ReaderSearchSheet> createState() => _ReaderSearchSheetState();
}

class _ReaderSearchSheetState extends State<ReaderSearchSheet> {
  late final TextEditingController _controller;
  late bool _matchCase;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _matchCase = widget.initialMatchCase;
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String text) {
    _debounceTimer?.cancel();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      widget.onClear();
      setState(() {});
      return;
    }
    setState(() {});
    if (trimmed.length < 2) return;
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      widget.onSearch(trimmed, _matchCase);
    });
  }

  void _submitNow() {
    _debounceTimer?.cancel();
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) {
      widget.onSearch(trimmed, _matchCase);
    }
  }

  void _toggleMatchCase() {
    setState(() => _matchCase = !_matchCase);
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) {
      widget.onSearch(trimmed, _matchCase);
    }
  }

  void _clearInput() {
    _debounceTimer?.cancel();
    _controller.clear();
    widget.onClear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final primaryAccent = Theme.of(context).colorScheme.primary;

    return Container(
      height: MediaQuery.of(context).size.height * 0.80,
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border.all(color: colors.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: SafeArea(
        child: Column(
          children: [
            // Grab handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Search Bar Row
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.search,
                    onChanged: _onQueryChanged,
                    onSubmitted: (_) => _submitNow(),
                    autofocus: widget.initialQuery.isEmpty,
                    decoration: InputDecoration(
                      hintText: 'Search in book...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_controller.text.isNotEmpty)
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: _clearInput,
                              tooltip: 'Clear',
                            ),
                          // [Aa] Case Sensitive Toggle Pill
                          Padding(
                            padding: const EdgeInsets.only(right: 8.0),
                            child: InkWell(
                              onTap: _toggleMatchCase,
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: _matchCase
                                      ? primaryAccent.withValues(alpha: 0.2)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: _matchCase
                                        ? primaryAccent
                                        : colors.border,
                                    width: 1.2,
                                  ),
                                ),
                                child: Text(
                                  'Aa',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _matchCase
                                        ? primaryAccent
                                        : colors.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      filled: true,
                      fillColor: colors.inputBackground,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<bool>(
                  valueListenable: widget.isSearchingNotifier,
                  builder: (context, isSearching, _) {
                    return isSearching
                        ? Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            child: const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.2),
                            ),
                          )
                        : IconButton(
                            icon: const Icon(Icons.arrow_forward_rounded),
                            tooltip: 'Search',
                            onPressed: _submitNow,
                          );
                  },
                ),
              ],
            ),

            const SizedBox(height: 10),

            // Match count header bar
            ValueListenableBuilder<int>(
              valueListenable: widget.totalMatchesNotifier,
              builder: (context, totalMatches, _) {
                return ValueListenableBuilder<bool>(
                  valueListenable: widget.isSearchingNotifier,
                  builder: (context, isSearching, _) {
                    if (totalMatches == 0 && !isSearching) {
                      return const SizedBox.shrink();
                    }
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        isSearching
                            ? (totalMatches > 0
                                ? '$totalMatches matches found so far (searching...)'
                                : 'Searching chapters...')
                            : '$totalMatches match${totalMatches == 1 ? '' : 'es'} found',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: isSearching ? primaryAccent : colors.textMuted,
                        ),
                      ),
                    );
                  },
                );
              },
            ),

            const SizedBox(height: 6),

            // Results List
            Expanded(
              child: ValueListenableBuilder<List<SearchSection>>(
                valueListenable: widget.sectionsNotifier,
                builder: (context, sections, _) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: widget.isSearchingNotifier,
                    builder: (context, isSearching, _) {
                      if (_controller.text.trim().isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.search_rounded, size: 48, color: colors.textMuted.withValues(alpha: 0.4)),
                              const SizedBox(height: 12),
                              Text(
                                'Type to search the book',
                                style: TextStyle(color: colors.textMuted, fontSize: 14),
                              ),
                            ],
                          ),
                        );
                      }

                      if (sections.isEmpty) {
                        if (isSearching) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Scanning chapters...',
                                  style: TextStyle(color: colors.textMuted, fontSize: 13),
                                ),
                              ],
                            ),
                          );
                        } else {
                          return Center(
                            child: Text(
                              'No matches found for "${_controller.text}"',
                              style: TextStyle(color: colors.textMuted, fontSize: 13),
                            ),
                          );
                        }
                      }

                      // Build grouped list
                      int runningIndex = 0;
                      final sectionStartIndices = <int>[];
                      for (final sec in sections) {
                        sectionStartIndices.add(runningIndex);
                        runningIndex += sec.subitems.length;
                      }

                      return ListView.builder(
                        itemCount: sections.length,
                        itemBuilder: (context, sectionIdx) {
                          final section = sections[sectionIdx];
                          final startIdx = sectionStartIndices[sectionIdx];

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Chapter header
                              Container(
                                margin: const EdgeInsets.only(top: 8, bottom: 4),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: colors.inputBackground,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.bookmark_outline_rounded, size: 15, color: colors.textMuted),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        section.label,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: colors.textPrimary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: colors.surfaceCard,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '${section.matchCount}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: primaryAccent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Excerpts in section
                              ...List.generate(section.subitems.length, (itemIdx) {
                                final item = section.subitems[itemIdx];
                                final globalIdx = startIdx + itemIdx;

                                return InkWell(
                                  onTap: () => widget.onSelectMatch(item, globalIdx),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    margin: const EdgeInsets.symmetric(vertical: 2),
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(color: colors.border.withValues(alpha: 0.5), width: 0.5),
                                      ),
                                    ),
                                    child: _buildExcerptText(item.excerpt, colors),
                                  ),
                                );
                              }),
                            ],
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExcerptText(SearchExcerpt excerpt, FoliateThemeColors colors) {
    if (excerpt.match.isEmpty) {
      return Text(
        excerpt.fullText,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, height: 1.4, color: colors.textSecondary),
      );
    }

    return RichText(
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(
          fontSize: 13,
          height: 1.4,
          color: colors.textSecondary,
        ),
        children: [
          TextSpan(text: excerpt.pre),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
                  width: 1,
                ),
              ),
              child: Text(
                excerpt.match,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
          TextSpan(text: excerpt.post),
        ],
      ),
    );
  }
}


/// Floating contextual highlight palette triggered on text selection
class ReaderAnnotationBar extends StatefulWidget {
  final String selectedText;
  final String? cfi;
  final String? bookTitle;
  final String? author;
  final String? coverUri;
  final void Function(String cfi, String color, String? note) onSave;
  final VoidCallback onDismiss;
  final VoidCallback? onBeforeAction;

  const ReaderAnnotationBar({
    super.key,
    required this.selectedText,
    this.cfi,
    this.bookTitle,
    this.author,
    this.coverUri,
    required this.onSave,
    required this.onDismiss,
    this.onBeforeAction,
  });

  @override
  State<ReaderAnnotationBar> createState() => _ReaderAnnotationBarState();
}

class _ReaderAnnotationBarState extends State<ReaderAnnotationBar> {
  String _selectedColor = Annotation.colorYellow;
  final TextEditingController _noteController = TextEditingController();
  bool _showNoteField = false;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Color _parseHex(String hex) {
    final clean = hex.replaceAll('#', '');
    return Color(int.parse('FF$clean', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;

    final isShortTerm = widget.selectedText.trim().split(RegExp(r'\s+')).length <= 4;

    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Selected Quote Preview & Quick Action Bar
          Row(
            children: [
              Expanded(
                child: Text(
                  '“${widget.selectedText}”',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
              if (isShortTerm)
                IconButton(
                  icon: const Icon(Icons.menu_book_rounded, size: 18),
                  tooltip: 'Define',
                  onPressed: () {
                    final queryText = widget.selectedText;
                    widget.onBeforeAction?.call();
                    DictionaryLookupSheet.show(
                      context,
                      query: queryText,
                    );
                  },
                ),
              IconButton(
                icon: const Icon(Icons.format_quote_rounded, size: 18),
                tooltip: 'Quote Card',
                onPressed: () {
                  final quote = widget.selectedText;
                  final bTitle = widget.bookTitle;
                  final bAuthor = widget.author;
                  final bCover = widget.coverUri;
                  widget.onBeforeAction?.call();
                  QuoteCardGeneratorSheet.show(
                    context,
                    quoteText: quote,
                    bookTitle: bTitle,
                    author: bAuthor,
                    coverUri: bCover,
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 18),
                tooltip: 'Copy',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.selectedText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Quote copied to clipboard')),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: widget.onDismiss,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Color Chips Row
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final colorHex in Annotation.defaultColors)
                        GestureDetector(
                          onTap: () =>
                              setState(() => _selectedColor = colorHex),
                          child: Container(
                            margin: const EdgeInsets.only(right: 10),
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: _parseHex(colorHex),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _selectedColor == colorHex
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  _showNoteField ? Icons.speaker_notes_off_rounded : Icons.note_add_rounded,
                  size: 20,
                ),
                tooltip: 'Add Note',
                onPressed: () => setState(() => _showNoteField = !_showNoteField),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                ),
                onPressed: () {
                  if (widget.cfi != null) {
                    widget.onSave(
                      widget.cfi!,
                      _selectedColor,
                      _noteController.text.trim().isNotEmpty
                          ? _noteController.text.trim()
                          : null,
                    );
                  }
                  widget.onDismiss();
                },
                child: const Text('Highlight'),
              ),
            ],
          ),

          // Note Field (if enabled)
          if (_showNoteField) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _noteController,
              decoration: InputDecoration(
                hintText: 'Add an optional note...',
                filled: true,
                fillColor: colors.inputBackground,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Modal bottom sheet to view, edit color/note, or delete an existing highlight
class AnnotationEditSheet extends StatefulWidget {
  final Annotation annotation;
  final String? bookTitle;
  final String? author;
  final String? coverUri;
  final void Function(Annotation updated) onUpdate;
  final VoidCallback onDelete;

  const AnnotationEditSheet({
    super.key,
    required this.annotation,
    this.bookTitle,
    this.author,
    this.coverUri,
    required this.onUpdate,
    required this.onDelete,
  });

  @override
  State<AnnotationEditSheet> createState() => _AnnotationEditSheetState();
}

class _AnnotationEditSheetState extends State<AnnotationEditSheet> {
  late String _currentColor;
  late final TextEditingController _noteController;

  @override
  void initState() {
    super.initState();
    _currentColor = widget.annotation.color;
    _noteController = TextEditingController(text: widget.annotation.note ?? '');
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Color _parseHex(String hex) {
    final clean = hex.replaceAll('#', '');
    return Color(int.parse('FF$clean', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;

    final isShortTerm = widget.annotation.text.trim().isNotEmpty &&
        widget.annotation.text.trim().split(RegExp(r'\s+')).length <= 4;

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border.all(color: colors.border),
      ),
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Grab handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Highlight',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                if (isShortTerm)
                  IconButton(
                    icon: const Icon(Icons.menu_book_rounded, size: 18),
                    tooltip: 'Define',
                    onPressed: () {
                      DictionaryLookupSheet.show(
                        context,
                        query: widget.annotation.text,
                      );
                    },
                  ),
                IconButton(
                  icon: const Icon(Icons.format_quote_rounded, size: 18),
                  tooltip: 'Create Quote Card',
                  onPressed: () {
                    QuoteCardGeneratorSheet.show(
                      context,
                      quoteText: widget.annotation.text,
                      bookTitle: widget.bookTitle,
                      author: widget.author,
                      coverUri: widget.coverUri,
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  tooltip: 'Copy',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.annotation.text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Quote copied to clipboard')),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: AdwaitaColors.libadwaitaRed,
                  ),
                  tooltip: 'Delete',
                  onPressed: () {
                    widget.onDelete();
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.inputBackground,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                '“${widget.annotation.text}”',
                style: const TextStyle(
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Color selection row
            Row(
              children: [
                for (final colorHex in Annotation.defaultColors)
                  GestureDetector(
                    onTap: () {
                      setState(() => _currentColor = colorHex);
                      final updated = widget.annotation.copyWith(
                        color: colorHex,
                        note: _noteController.text.trim().isNotEmpty
                            ? _noteController.text.trim()
                            : null,
                      );
                      widget.onUpdate(updated);
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 10),
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: _parseHex(colorHex),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _currentColor == colorHex
                              ? Colors.white
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            TextField(
              controller: _noteController,
              decoration: InputDecoration(
                hintText: 'Add an optional note...',
                filled: true,
                fillColor: colors.inputBackground,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: colors.border),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: (text) {
                final updated = widget.annotation.copyWith(
                  color: _currentColor,
                  note: text.trim().isNotEmpty ? text.trim() : null,
                );
                widget.onUpdate(updated);
              },
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                side: BorderSide(color: colors.border),
                foregroundColor: colors.textPrimary,
              ),
              icon: const Icon(Icons.format_quote_rounded, size: 18),
              label: const Text('Share Quote Card'),
              onPressed: () {
                QuoteCardGeneratorSheet.show(
                  context,
                  quoteText: widget.annotation.text,
                  bookTitle: widget.bookTitle,
                  author: widget.author,
                  coverUri: widget.coverUri,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
