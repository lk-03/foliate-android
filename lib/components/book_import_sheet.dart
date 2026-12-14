import 'package:flutter/material.dart';
import '../services/services.dart';
import '../theme/theme.dart';

/// Shows the bottom sheet for importing EPUB files or linking a watched folder.
Future<void> showBookImportSheet(
  BuildContext context, {
  required VoidCallback onImportFiles,
  required VoidCallback onImportFolder,
}) {
  final colors = Theme.of(context).extension<FoliateThemeColors>() ??
      FoliateThemeColors.dark;
  final primaryAccent = Theme.of(context).colorScheme.primary;
  final typo = FoliateTypography.of(context);

  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.headerBar,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: colors.border),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: colors.textMuted.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  'Add to Library',
                  style: typo.sectionTitle.copyWith(color: colors.textPrimary),
                ),
              ),
              const SizedBox(height: 14),
              Material(
                color: colors.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  leading: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: primaryAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.file_present_rounded,
                      color: primaryAccent,
                      size: 22,
                    ),
                  ),
                  title: Text(
                    'Add File(s)',
                    style: typo.body.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Pick single or multiple .epub files',
                    style: typo.meta.copyWith(color: colors.textSecondary),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onImportFiles();
                  },
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: colors.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  leading: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: primaryAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.folder_open_rounded,
                      color: primaryAccent,
                      size: 22,
                    ),
                  ),
                  title: Text(
                    'Link Library Folder',
                    style: typo.body.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Auto-syncs new books on app launch & refresh',
                    style: typo.meta.copyWith(color: colors.textSecondary),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onImportFolder();
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}

/// Compact banner shown during multi-file or folder EPUB imports.
class BookImportProgressBanner extends StatelessWidget {
  final ImportProgress progress;

  const BookImportProgressBanner({
    super.key,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final primaryAccent = Theme.of(context).colorScheme.primary;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Importing ${progress.current} of ${progress.total}...',
                  style: typo.meta.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  '${progress.importedCount} added',
                  style: typo.meta.copyWith(color: colors.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value:
                  progress.total > 0 ? progress.current / progress.total : null,
              backgroundColor: colors.inputBackground,
              valueColor: AlwaysStoppedAnimation(primaryAccent),
            ),
            const SizedBox(height: 4),
            Text(
              progress.currentTitle,
              style: typo.meta.copyWith(color: colors.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
