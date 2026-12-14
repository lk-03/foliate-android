import 'dart:io';
import 'package:flutter/material.dart';
import '../components/components.dart';
import '../models/models.dart';
import '../services/services.dart';
import '../theme/theme.dart';
import 'reader_screen.dart';

/// Home Dashboard focused on Hero Resume, Continue Reading, and Reading Insights.
class HomeScreen extends StatefulWidget {
  final List<Book> books;
  final ReadingHabits? readingHabits;
  final int? accountCreationYear;
  final VoidCallback onNavigateToLibrary;
  final VoidCallback? onBooksChanged;
  final ValueChanged<int>? onDailyGoalChanged;
  final ValueChanged<int>? onYearlyGoalChanged;

  const HomeScreen({
    super.key,
    required this.books,
    this.readingHabits,
    this.accountCreationYear,
    required this.onNavigateToLibrary,
    this.onBooksChanged,
    this.onDailyGoalChanged,
    this.onYearlyGoalChanged,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _userName = 'Reader';
  int _accountCreationYear = 2024;

  @override
  void initState() {
    super.initState();
    _loadAccountCreationYear();
    _loadUserName();
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadUserName();
  }

  Future<void> _loadUserName() async {
    final name = await StorageService.instance.getUserName();
    if (mounted) {
      setState(() => _userName = name);
    }
  }

  Future<void> _loadAccountCreationYear() async {
    final year = await StorageService.instance.getAccountCreationYear();
    if (mounted) {
      setState(() => _accountCreationYear = year);
    }
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  String _getFormattedDate() {
    final now = DateTime.now();
    const days = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
    ];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final dayName = days[now.weekday - 1];
    final monthName = months[now.month - 1];
    return '$dayName, $monthName ${now.day}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final primaryAccent = Theme.of(context).colorScheme.primary;

    final habits = widget.readingHabits ?? const ReadingHabits();

    // Sort strictly by most recently read/updated so Continue Reading shows the last book opened
    final sortedBooks = List<Book>.from(widget.books)
      ..sort((a, b) {
        final aTime = a.lastReadAt ?? a.updatedAt ?? a.addedAt;
        final bTime = b.lastReadAt ?? b.updatedAt ?? b.addedAt;
        return bTime.compareTo(aTime);
      });

    final recentBooks = sortedBooks.take(5).toList();
    final currentBook = recentBooks.isNotEmpty ? recentBooks.first : null;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 92),
      children: [
        // 1. Top Header: Date, Greeting, and Streak Flame Pill
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _getFormattedDate().toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.meta.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: primaryAccent,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${_getGreeting()}, $_userName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.display,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Streak Flame Pill
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AdwaitaColors.amberStreak.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AdwaitaColors.amberStreak.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.local_fire_department_rounded,
                    size: 16,
                    color: AdwaitaColors.amberStreak,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${habits.currentStreak} Days',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AdwaitaColors.amberStreak,
                    ),
                  ),
                ],
              ),
            ),
      ],
    ),

        const SizedBox(height: 16),

        // 2. Currently Reading Hero Card (if active book exists)
        if (currentBook != null) ...[
          _buildCurrentlyReadingHero(currentBook, colors),
          const SizedBox(height: 24),
        ] else ...[
          _buildWelcomeBanner(colors),
          const SizedBox(height: 24),
        ],

        // 3. Section: Continue Reading Horizontal Carousel
        _buildSectionHeader(
          title: 'Continue Reading',
          subtitle: '${recentBooks.length} books in Your Library',
          actionText: 'Your Library',
          onAction: widget.onNavigateToLibrary,
          colors: colors,
        ),
        const SizedBox(height: 12),

        if (recentBooks.isNotEmpty)
          SizedBox(
            height: 300,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: recentBooks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, idx) {
                final b = recentBooks[idx];
                return TactileRecentBookCard(
                  book: b,
                  onTap: () => _openBook(b),
                );
              },
            ),
          )
        else
          _buildEmptyLibraryPrompt(colors),

        const SizedBox(height: 28),

        // 4. Section: Reading Insights & Habits Tracker
        ReadingInsightsCard(
          habits: habits,
          activeBook: currentBook,
          onKeepReading: () => currentBook != null
              ? _openBook(currentBook)
              : widget.onNavigateToLibrary(),
          onDailyGoalChanged: widget.onDailyGoalChanged,
          onYearlyGoalChanged: widget.onYearlyGoalChanged,
        ),

        const SizedBox(height: 28),

        // 7. Section: Books Read in [Year] (Apple Books style with year navigation)
        YearlyBooksReadSection(
          books: widget.books,
          habits: habits,
          accountCreationYear: widget.accountCreationYear ?? _accountCreationYear,
          onBookTap: _openBook,
        ),
      ],
    );
  }

  Widget _buildSectionHeader({
    IconData? icon,
    required String title,
    required String subtitle,
    String? actionText,
    VoidCallback? onAction,
    required FoliateThemeColors colors,
  }) {
    final primaryAccent = Theme.of(context).colorScheme.primary;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: primaryAccent),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: colors.textMuted),
              ),
            ],
          ),
        ),
        if (actionText != null && onAction != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  actionText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: primaryAccent,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: primaryAccent,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCurrentlyReadingHero(Book book, FoliateThemeColors colors) {
    final primaryAccent = Theme.of(context).colorScheme.primary;
    final percent = book.displayPercentage;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      decoration: const BoxDecoration(
        color: Colors.transparent,
      ),
      child: Row(
        children: [
          // Cover Thumbnail with tactile spine depth
          Container(
            width: 56,
            height: 80,
            decoration: BoxDecoration(
              color: colors.inputBackground,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(3),
                bottomLeft: Radius.circular(3),
                topRight: Radius.circular(8),
                bottomRight: Radius.circular(8),
              ),
              border: Border.all(color: colors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (book.coverUri != null && File(book.coverUri!).existsSync())
                  Image.file(File(book.coverUri!), fit: BoxFit.cover)
                else
                  Center(
                    child: Icon(
                      Icons.auto_stories_rounded,
                      size: 24,
                      color: primaryAccent,
                    ),
                  ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.black.withValues(alpha: 0.4),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 14),

          // Title, Status, and Resume Button
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: primaryAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'CURRENTLY READING',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.4,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$percent% completed • ${book.author}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 10),

          // Primary Accent Resume Button
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryAccent,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text(
              'Resume',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            onPressed: () => _openBook(book),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeBanner(FoliateThemeColors colors) {
    final primaryAccent = Theme.of(context).colorScheme.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: primaryAccent.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.menu_book_rounded,
              size: 26,
              color: primaryAccent,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Welcome to Foliate',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  'Import an EPUB or link a folder to start reading.',
                  style: TextStyle(fontSize: 12, color: colors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyLibraryPrompt(FoliateThemeColors colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border.withValues(alpha: 0.25)),
      ),
      child: Center(
        child: Text(
          'No books in your library yet. Tap + in Library to import EPUBs.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: colors.textMuted),
        ),
      ),
    );
  }

  Future<void> _openBook(Book book) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ReaderScreen(book: book),
      ),
    );
    widget.onBooksChanged?.call();
  }
}
