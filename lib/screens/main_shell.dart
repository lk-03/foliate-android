import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/components.dart';
import '../models/models.dart';
import '../services/services.dart';
import '../theme/theme.dart';
import '../utils/layout_helper.dart';
import 'annotations_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'reader_screen.dart';

/// Top-level mobile navigation shell hosting the Swipeable PageView,
/// Bottom Navigation Bar, and HeaderBar.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;
  late final PageController _pageController;

  List<Book> _books = [];

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentIndex);
    _initStorageAndBooks();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _initStorageAndBooks() async {
    await StorageService.instance.preseedSampleBookIfNeeded();
    await _reloadBooks();
    await _reloadAnnotations();
    await _reloadHabits();
    _autoScanLinkedFolders();
    _checkFirstLaunchOnboarding();
    _checkForUpdatesSilently();
  }

  Future<void> _checkForUpdatesSilently() async {
    try {
      final info = await UpdateService.instance.checkForUpdate();
      if (info != null && info.hasUpdate && mounted) {
        await Future.delayed(const Duration(seconds: 2));
        if (mounted) {
          UpdateAvailableDialog.show(context, updateInfo: info);
        }
      }
    } catch (_) {
      // Ignore background check errors
    }
  }

  Future<void> _checkFirstLaunchOnboarding() async {
    final isFirst = await StorageService.instance.isFirstLaunch();
    if (isFirst && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            isDismissible: false,
            enableDrag: false,
            backgroundColor: Colors.transparent,
            builder: (_) => OnboardingWelcomeSheet(
              onCompleted: () async {
                await _reloadBooks();
                await _reloadHabits();
                if (mounted) {
                  setState(() {});
                }
              },
            ),
          );
        }
      });
    }
  }

  Future<void> _reloadBooks() async {
    final loaded = await StorageService.instance.getBooks();
    if (mounted) {
      setState(() {
        _books = loaded;
      });
    }
  }

  Future<void> _reloadAnnotations() async {
    final loaded = await StorageService.instance.getAllAnnotations();
    if (mounted) {
      setState(() {
        _annotations = loaded;
      });
    }
  }

  Future<void> _reloadHabits() async {
    final habits = await StorageService.instance.getReadingHabits();
    if (mounted) {
      setState(() {
        _readingHabits = habits;
      });
    }
  }

  Future<void> _autoScanLinkedFolders() async {
    final newBooks = await FolderSyncService.instance.scanAllLinkedFolders();
    if (newBooks.isNotEmpty && mounted) {
      await _reloadBooks();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Auto-synced ${newBooks.length} new book${newBooks.length == 1 ? '' : 's'} from linked folder'),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _navigateToPage(int index) {
    final target = index.clamp(0, 2);
    if (_currentIndex == target) return;
    HapticFeedback.selectionClick();
    setState(() => _currentIndex = target);
    if (target == 0) {
      _reloadHabits();
    }
    if (target == 2) {
      _reloadAnnotations();
    }
    if (_pageController.hasClients) {
      _pageController.jumpToPage(target);
    }
  }

  ReadingHabits _readingHabits = const ReadingHabits();
  List<Annotation> _annotations = [];
  ImportProgress? _importProgress;

  void _openImportSheet() {
    showBookImportSheet(
      context,
      onImportFiles: _importFiles,
      onImportFolder: _importFolder,
    );
  }

  Future<void> _importFiles() async {
    final imported = await FolderSyncService.instance.pickAndImportFiles(
      onProgress: (p) {
        if (mounted) setState(() => _importProgress = p);
      },
    );
    if (!mounted) return;
    setState(() => _importProgress = null);
    if (imported.isNotEmpty) {
      await _reloadBooks();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${imported.length} new book${imported.length == 1 ? '' : 's'}',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _importFolder() async {
    final hasPerm = await StoragePermissionService.ensurePermission(context);
    if (!hasPerm) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Storage access is required to link and scan folders'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final imported = await FolderSyncService.instance.pickAndLinkFolder(
      onProgress: (p) {
        if (mounted) setState(() => _importProgress = p);
      },
    );
    if (!mounted) return;
    setState(() => _importProgress = null);
    await _reloadBooks();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          imported.isNotEmpty
              ? 'Linked folder: added ${imported.length} book${imported.length == 1 ? '' : 's'}'
              : 'Folder linked (all books up to date or already added)',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget? _buildImportFab(Color primaryAccent) {
    if (_currentIndex != 0 && _currentIndex != 1) return null;
    final fgColor =
        ThemeData.estimateBrightnessForColor(primaryAccent) == Brightness.dark
            ? Colors.white
            : Colors.black;
    return FloatingActionButton(
      onPressed: _openImportSheet,
      tooltip: 'Add Book',
      backgroundColor: primaryAccent,
      foregroundColor: fgColor,
      shape: const CircleBorder(),
      child: const Icon(Icons.add_rounded, size: 26),
    );
  }

  String get _currentTitle {
    switch (_currentIndex) {
      case 0:
        return 'Home';
      case 1:
        return 'Library';
      case 2:
        return 'Highlights';
      default:
        return 'Foliate';
    }
  }

  List<Widget> _buildPages(Map<String, Book> booksMap) {
    return [
      HomeScreen(
        books: _books,
        readingHabits: _readingHabits,
        onNavigateToLibrary: () => _navigateToPage(1),
        onBooksChanged: () async {
          await _reloadBooks();
          await _reloadHabits();
        },
        onDailyGoalChanged: (newMins) async {
          final updated = await StorageService.instance.updateDailyReadingGoal(newMins);
          setState(() => _readingHabits = updated);
        },
        onYearlyGoalChanged: (newTarget) async {
          final updated = await StorageService.instance.updateYearlyReadingGoal(newTarget);
          setState(() => _readingHabits = updated);
        },
      ),
      LibraryScreen(
        books: _books,
        onAddBook: _openImportSheet,
        onRefresh: () async {
          await _autoScanLinkedFolders();
          await _reloadBooks();
        },
        onBooksChanged: _reloadBooks,
      ),
      AnnotationsScreen(
        annotations: _annotations,
        booksMap: booksMap,
        onAnnotationsChanged: _reloadAnnotations,
        onAnnotationTap: (annotation, book) {
          if (book != null) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ReaderScreen(
                  book: book,
                  initialCfi: annotation.cfi,
                ),
              ),
            ).then((_) => _reloadAnnotations());
          }
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final primaryAccent = Theme.of(context).colorScheme.primary;
    final booksMap = {for (final b in _books) b.hash: b};
    final pages = _buildPages(booksMap);
    final isWide = FoliateLayout.useDesktopChrome(context);

    return Shortcuts(
      shortcuts: FoliateShortcuts.shellShortcuts,
      child: Actions(
        actions: {
          NavigateShellTabIntent: CallbackAction<NavigateShellTabIntent>(
            onInvoke: (intent) => _navigateToPage(intent.tabIndex),
          ),
        },
        child: Focus(
          autofocus: true,
          child: isWide
              ? Scaffold(
                  backgroundColor: colors.windowBackground,
                  body: Row(
                    children: [
                      // Desktop Libadwaita Navigation Sidebar
                      _buildDesktopSidebar(colors, primaryAccent),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: colors.border,
                      ),
                      // Main Content Area
                      Expanded(
                        child: Scaffold(
                          backgroundColor: colors.windowBackground,
                          floatingActionButton: _buildImportFab(primaryAccent),
                          floatingActionButtonLocation:
                              FloatingActionButtonLocation.endFloat,
                          appBar: PreferredSize(
                            preferredSize: const Size.fromHeight(54),
                            child: Container(
                              decoration: BoxDecoration(
                                color: colors.headerBar,
                                border: Border(bottom: BorderSide(color: colors.border)),
                              ),
                              child: SafeArea(
                                bottom: false,
                                child: Row(
                                  children: [
                                    const SizedBox(width: 20),
                                    Text(
                                      _currentTitle,
                                      style: FoliateTypography.of(context).sectionTitle.copyWith(
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          body: Column(
                            children: [
                              if (_importProgress != null)
                                BookImportProgressBanner(
                                  progress: _importProgress!,
                                ),
                              Expanded(
                                child: pages[
                                    _currentIndex.clamp(0, pages.length - 1)],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Scaffold(
                  backgroundColor: colors.windowBackground,
                  floatingActionButton: _buildImportFab(primaryAccent),
                  floatingActionButtonLocation:
                      FloatingActionButtonLocation.endFloat,
                  // Mobile Top App Bar
                  appBar: PreferredSize(
                    preferredSize: const Size.fromHeight(54),
                    child: Container(
                      decoration: BoxDecoration(
                        color: colors.headerBar,
                        border: Border(bottom: BorderSide(color: colors.border)),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Row(
                          children: [
                            const SizedBox(width: 16),
                            AppLogo(
                              size: 28,
                              accentColor: primaryAccent,
                            ),
                            const SizedBox(width: 12),
                            Text(
                              _currentTitle,
                              style: FoliateTypography.of(context).sectionTitle.copyWith(
                                color: colors.textPrimary,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              icon: const Icon(Icons.settings_outlined, size: 22),
                              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                              tooltip: 'Settings',
                              onPressed: () => SettingsSheet.show(
                                context,
                                onRescan: () async {
                                  await _autoScanLinkedFolders();
                                  await _reloadBooks();
                                },
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Swipeable PageView Body
                  body: Column(
                    children: [
                      if (_importProgress != null)
                        BookImportProgressBanner(progress: _importProgress!),
                      Expanded(
                        child: PageView(
                          controller: _pageController,
                          physics: const BouncingScrollPhysics(),
                          onPageChanged: (index) {
                            if (_currentIndex == index) return;
                            HapticFeedback.selectionClick();
                            setState(() {
                              _currentIndex = index;
                            });
                            if (index == 0) {
                              _reloadHabits();
                            }
                            if (index == 2) {
                              _reloadAnnotations();
                            }
                          },
                          children: pages,
                        ),
                      ),
                    ],
                  ),

                  // Clean 3-tab Bottom Navigation Bar
                  bottomNavigationBar: _buildStitchBottomBar(colors, primaryAccent),
                ),
        ),
      ),
    );
  }

  Widget _buildDesktopSidebar(FoliateThemeColors colors, Color primaryAccent) {
    final typo = FoliateTypography.of(context);
    final navItems = [
      (index: 0, label: 'Home', icon: Icons.home_outlined, selectedIcon: Icons.home_rounded),
      (index: 1, label: 'Library', icon: Icons.auto_stories_outlined, selectedIcon: Icons.auto_stories_rounded),
      (index: 2, label: 'Highlights', icon: Icons.bookmarks_outlined, selectedIcon: Icons.bookmarks_rounded),
    ];

    return Container(
      width: 220,
      color: colors.headerBar,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header / Brand
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Row(
                children: [
                  AppLogo(size: 30, accentColor: primaryAccent),
                  const SizedBox(width: 12),
                  Text(
                    'Foliate',
                    style: typo.sectionTitle.copyWith(color: colors.textPrimary),
                  ),
                ],
              ),
            ),

            // Navigation Items
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: navItems.map((item) {
                  final isSelected = _currentIndex == item.index;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: isSelected
                          ? primaryAccent.withValues(alpha: 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _navigateToPage(item.index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Row(
                            children: [
                              Icon(
                                isSelected ? item.selectedIcon : item.icon,
                                size: 20,
                                color: isSelected ? primaryAccent : colors.textMuted,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                item.label,
                                style: typo.body.copyWith(
                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                  color: isSelected ? primaryAccent : colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),

            // Bottom Settings Tile
            Padding(
              padding: const EdgeInsets.all(10),
              child: Material(
                color: Colors.transparent,
                child: ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  leading: const Icon(Icons.settings_outlined, size: 20),
                  title: Text(
                    'Settings',
                    style: typo.body.copyWith(color: colors.textPrimary),
                  ),
                  onTap: () => SettingsSheet.show(
                    context,
                    onRescan: () async {
                      await _autoScanLinkedFolders();
                      await _reloadBooks();
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStitchBottomBar(FoliateThemeColors colors, Color primaryAccent) {
    final typo = FoliateTypography.of(context);
    final onActivePill =
        ThemeData.estimateBrightnessForColor(primaryAccent) == Brightness.dark
            ? Colors.white
            : Colors.black;
    final items = [
      (
        index: 0,
        label: 'Home',
        icon: Icons.home_outlined,
        selectedIcon: Icons.home_rounded,
      ),
      (
        index: 1,
        label: 'Library',
        icon: Icons.auto_stories_outlined,
        selectedIcon: Icons.auto_stories_rounded,
      ),
      (
        index: 2,
        label: 'Highlights',
        icon: Icons.bookmarks_outlined,
        selectedIcon: Icons.bookmarks_rounded,
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: colors.headerBar,
        border: Border(
          top: BorderSide(
            color: colors.border.withValues(alpha: 0.8),
            width: 0.8,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: items.map((item) {
              final isSelected = _currentIndex == item.index;
              return Expanded(
                child: InkWell(
                  onTap: () => _navigateToPage(item.index),
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 56,
                        height: 30,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            AnimatedScale(
                              scale: isSelected ? 1.0 : 0.0,
                              duration: Duration(milliseconds: isSelected ? 220 : 160),
                              curve: isSelected ? Curves.easeOutBack : Curves.easeInCubic,
                              child: AnimatedOpacity(
                                opacity: isSelected ? 1.0 : 0.0,
                                duration: Duration(milliseconds: isSelected ? 180 : 130),
                                curve: Curves.easeInOut,
                                child: Container(
                                  width: 56,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: primaryAccent,
                                    borderRadius: BorderRadius.circular(15),
                                  ),
                                ),
                              ),
                            ),
                            AnimatedScale(
                              scale: isSelected ? 1.0 : 0.92,
                              duration: Duration(milliseconds: isSelected ? 200 : 150),
                              curve: isSelected ? Curves.easeOutCubic : Curves.easeInCubic,
                              child: Icon(
                                isSelected ? item.selectedIcon : item.icon,
                                size: 20,
                                color: isSelected ? onActivePill : colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        style: typo.meta.copyWith(
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected ? primaryAccent : colors.textMuted,
                        ),
                        child: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}


