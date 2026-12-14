import 'dart:io';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../theme/theme.dart';

/// Editorial grid book card with stripped 2:3 cover, slim progress bar, and 14sp/12sp metadata.
class BookCard extends StatelessWidget {
  final Book book;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onTogglePin;

  const BookCard({
    super.key,
    required this.book,
    required this.onTap,
    this.onLongPress,
    this.onToggleFavorite,
    this.onTogglePin,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final primaryAccent = Theme.of(context).colorScheme.primary;
    final progress = (book.displayPercentage / 100.0).clamp(0.0, 1.0);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Clean 2:3 Cover Artwork Container (no heavy borders/shadows/badge overlays)
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (book.coverUri != null &&
                        File(book.coverUri!).existsSync())
                      Image.file(
                        File(book.coverUri!),
                        fit: BoxFit.cover,
                      )
                    else
                      Container(
                        color: colors.inputBackground,
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              book.title.isNotEmpty
                                  ? book.title[0].toUpperCase()
                                  : 'B',
                              style: typo.display.copyWith(
                                color: primaryAccent,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              book.title,
                              textAlign: TextAlign.center,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: typo.meta.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Subtle top-left pin marker when pinned
                    if (book.isPinned)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.48),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.push_pin_rounded,
                            size: 13,
                            color: primaryAccent,
                          ),
                        ),
                      ),

                    // Subtle top-right favorite heart marker
                    if (book.isFavorite)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.48),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.favorite_rounded,
                            size: 13,
                            color: Color(0xFFFF6B81),
                          ),
                        ),
                      ),

                    // Slim 3px flush bottom progress rule
                    if (book.displayPercentage > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ColoredBox(
                                color: Colors.black.withValues(alpha: 0.35),
                              ),
                            ),
                            FractionallySizedBox(
                              widthFactor: progress,
                              alignment: Alignment.centerLeft,
                              child: ColoredBox(color: primaryAccent),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),

            // Title (14sp)
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: typo.body.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 2),

            // Author (12sp)
            Text(
              book.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.meta.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
