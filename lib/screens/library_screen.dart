import 'package:flutter/material.dart';
import '../components/components.dart';
import '../models/models.dart';
import '../services/services.dart';
import '../theme/theme.dart';
import 'reader_screen.dart';

enum LibraryCategory {
  all('All'),
  reading('Reading'),
  favorites('Favorites'),
  pinned('Pinned'),
  finished('Finished');

  final String label;
  const LibraryCategory(this.label);
}

/// Mobile Library Catalog Screen with 3-column grid, filter pills, pull-to-refresh,
/// and batch file / folder linking options.
class LibraryScreen extends StatefulWidget {
  final List<Book> books;
  final VoidCallback? onAddBook;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onBooksChanged;

  const LibraryScreen({
    super.key,
    required this.books,
    this.onAddBook,
    this.onRefresh,
    this.onBooksChanged,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with AutomaticKeepAliveClientMixin {
  LibraryCategory _selectedCategory = LibraryCategory.all;

  @override
  bool get wantKeepAlive => true;

  List<Book> get _filteredBooks {
    final List<Book> base;
    switch (_selectedCategory) {
      case LibraryCategory.reading:
        base = widget.books
            .where((b) => b.percentage > 0 && b.percentage < 100)
            .toList();
      case LibraryCategory.favorites:
        base = widget.books.where((b) => b.isFavorite).toList();
      case LibraryCategory.pinned:
        base = widget.books.where((b) => b.isPinned).toList();
      case LibraryCategory.finished:
        base = widget.books.where((b) => b.percentage >= 100).toList();
      case LibraryCategory.all:
        base = widget.books;
    }

    // Always float pinned books to the top while preserving relative order.
    if (base.isEmpty || _selectedCategory == LibraryCategory.pinned) {
      return base;
    }
    final pinned = <Book>[];
    final unpinned = <Book>[];
    for (final book in base) {
      if (book.isPinned) {
        pinned.add(book);
      } else {
        unpinned.add(book);
      }
    }
    return [...pinned, ...unpinned];
  }

  void _showBookActionsSheet(
    BuildContext context,
    Book book,
    FoliateThemeColors colors,
    Color primaryAccent,
  ) {
    final typo = FoliateTypography.of(context);
    showModalBottomSheet(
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
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: colors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.sectionTitle.copyWith(color: colors.textPrimary),
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: Icon(
                    Icons.info_outline_rounded,
                    color: primaryAccent,
                  ),
                  title: Text(
                    'Book Info & Metadata',
                    style: typo.body.copyWith(color: colors.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showBookInfoSheet(context, book, colors, primaryAccent);
                  },
                ),
                ListTile(
                  leading: Icon(
                    book.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    color: primaryAccent,
                  ),
                  title: Text(
                    book.isPinned ? 'Unpin from Top' : 'Pin to Top',
                    style: typo.body.copyWith(color: colors.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await StorageService.instance.togglePinned(book.hash);
                    widget.onBooksChanged?.call();
                  },
                ),
                ListTile(
                  leading: Icon(
                    book.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: primaryAccent,
                  ),
                  title: Text(
                    book.isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
                    style: typo.body.copyWith(color: colors.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await StorageService.instance.toggleFavorite(book.hash);
                    widget.onBooksChanged?.call();
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.delete_outline_rounded,
                    color: AdwaitaColors.libadwaitaRed,
                  ),
                  title: Text(
                    'Remove from Library',
                    style: typo.body.copyWith(color: AdwaitaColors.libadwaitaRed),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await StorageService.instance.removeBook(book.hash);
                    widget.onBooksChanged?.call();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showBookInfoSheet(
    BuildContext context,
    Book initialBook,
    FoliateThemeColors colors,
    Color primaryAccent,
  ) {
    final typo = FoliateTypography.of(context);
    var currentBook = initialBook;
    var isRefreshing = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final sizeLabel = currentBook.fileSize != null
                ? '${(currentBook.fileSize! / (1024 * 1024)).toStringAsFixed(2)} MB'
                : 'Unknown';

            Widget infoRow(String label, String? value) {
              if (value == null || value.trim().isEmpty) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(
                        label,
                        style: typo.meta.copyWith(color: colors.textSecondary),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value,
                        style: typo.body.copyWith(
                          color: colors.textPrimary,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
              ),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.headerBar,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(color: colors.border),
              ),
              child: SafeArea(
                top: false,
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
                          color: colors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            currentBook.title,
                            style: typo.sectionTitle
                                .copyWith(color: colors.textPrimary),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: isRefreshing
                              ? null
                              : () async {
                                  setSheetState(() => isRefreshing = true);
                                  try {
                                    final bytes = await StorageService.instance
                                        .getBookBytes(currentBook);
                                    if (bytes != null && bytes.isNotEmpty) {
                                      final coversDir = await StorageService
                                          .instance.coversDirectory;
                                      final fresh =
                                          await EpubService.parseEpubBytes(
                                        bytes: bytes,
                                        sourceFilePath: currentBook.filePath,
                                        coversDir: coversDir,
                                      );
                                      final merged = currentBook.copyWith(
                                        title: fresh.title,
                                        author: fresh.author,
                                        coverUri: fresh.coverUri ??
                                            currentBook.coverUri,
                                        description: fresh.description,
                                        publisher: fresh.publisher,
                                        language: fresh.language,
                                        publishedDate: fresh.publishedDate,
                                        subjects: fresh.subjects,
                                        fileSize:
                                            fresh.fileSize ?? currentBook.fileSize,
                                      );
                                      await StorageService.instance
                                          .saveBook(merged);
                                      widget.onBooksChanged?.call();
                                      if (ctx.mounted) {
                                        setSheetState(() {
                                          currentBook = merged;
                                        });
                                      }
                                    }
                                  } finally {
                                    if (ctx.mounted) {
                                      setSheetState(() => isRefreshing = false);
                                    }
                                  }
                                },
                          icon: isRefreshing
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: primaryAccent,
                                  ),
                                )
                              : Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                  color: primaryAccent,
                                ),
                          label: Text(
                            'Refresh Metadata',
                            style: typo.meta.copyWith(
                              color: primaryAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            infoRow('Author', currentBook.author),
                            infoRow('Publisher', currentBook.publisher),
                            infoRow('Language', currentBook.language),
                            infoRow('Published', currentBook.publishedDate),
                            infoRow('File Size', sizeLabel),
                            if (currentBook.subjects.isNotEmpty)
                              infoRow(
                                'Subjects',
                                currentBook.subjects.join(', '),
                              ),
                            if (currentBook.description != null &&
                                currentBook.description!.trim().isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Description',
                                style: typo.meta
                                    .copyWith(color: colors.textSecondary),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                currentBook.description!,
                                style: typo.body.copyWith(
                                  color: colors.textPrimary,
                                  fontSize: 14,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final primaryAccent = Theme.of(context).colorScheme.primary;
    final filtered = _filteredBooks;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          // Filter Category Pills
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: SizedBox(
              height: 40,
              child: ListView.separated(
                physics: const BouncingScrollPhysics(),
                scrollDirection: Axis.horizontal,
                itemCount: LibraryCategory.values.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final cat = LibraryCategory.values[index];
                  final isSelected = _selectedCategory == cat;

                  return GestureDetector(
                    onTap: () => setState(() => _selectedCategory = cat),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? primaryAccent.withValues(alpha: 0.16)
                            : colors.inputBackground,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        cat.label,
                        style: typo.meta.copyWith(
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected
                              ? primaryAccent
                              : colors.textSecondary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),

          // Responsive Books Grid with Pull-to-Refresh (2-column floor on narrow phones)
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                if (widget.onRefresh != null) {
                  await widget.onRefresh!();
                }
              },
              color: primaryAccent,
              backgroundColor: colors.surfaceCard,
              child: filtered.isEmpty
                  ? ListView(
                      physics: const BouncingScrollPhysics(),
                      children: [
                        SizedBox(
                          height: MediaQuery.of(context).size.height * 0.4,
                          child: Center(
                            child: Text(
                              'No books in ${_selectedCategory.label}',
                              style: typo.body.copyWith(color: colors.textMuted),
                            ),
                          ),
                        ),
                      ],
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        final crossAxisCount = width < 420
                            ? 2
                            : (width < 650
                                ? 3
                                : (width / 160).clamp(3, 6).toInt());
                        return GridView.builder(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: crossAxisCount,
                            childAspectRatio: 0.56,
                            crossAxisSpacing: 16,
                            mainAxisSpacing: 20,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final book = filtered[index];
                            return BookCard(
                              book: book,
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        ReaderScreen(book: book),
                                  ),
                                );
                                widget.onBooksChanged?.call();
                              },
                              onLongPress: () => _showBookActionsSheet(
                                context,
                                book,
                                colors,
                                primaryAccent,
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
