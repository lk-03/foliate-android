# Google Auth & Cross-Device Sync Readiness Checklist

This checklist documents what is already ready in Foliate and what remains to be implemented before enabling optional Google Sign-In and multi-device data synchronization.

---

## Already in Place

- [x] **Content-addressed book identity (`SHA-256`)** — `EpubService.computeHash` keys every `Book` by the SHA-256 hash of its EPUB bytes so identical books match across devices regardless of local file paths (`lib/services/epub_service.dart`, `lib/models/book.dart`).
- [x] **Engine-agnostic location anchors & legacy CFI parser** — `BookProgressRecord` stores `(chapterIndex, charOffset, percentage, updatedAt)` alongside optional `epubcfi(...)`, including `BookProgressRecord.fromSupabaseMap` and `parseAnchorHint` (`lib/services/book_progress_repository.dart`).
- [x] **Sync-ready highlight & bookmark schemas** — `Annotation` and `Bookmark` include UUID `id`, `bookHash`, `chapterIndex`, `charOffset`, `quotePrefix`/`quoteSuffix`, `createdAt`, and `updatedAt` (`lib/models/annotation.dart`, `lib/models/bookmark.dart`).
- [x] **Decoupled reader persistence seam** — `ReaderScreen` persists progress, bookmarks, annotations, and per-book settings through `BookProgressRepository`.
- [x] **Isolated global default vs. per-book reader settings** — Global defaults (`getDefaultReaderSettings` / `saveDefaultReaderSettings`) and per-book overrides (`getBookSettings` / `saveBookSettings` / `resetBookSettingsToDefault`) are cleanly separated (`lib/services/storage_service.dart`).

---

## Action Items Before Enabling Google Auth & Cloud Sync

### 1. Auth Provider, Backend & Platform Config
- [ ] Choose auth/cloud backend (e.g., Supabase Auth + Postgres RLS, Firebase Auth + Firestore, or Google Drive `appDataFolder`) and add dependencies to `pubspec.yaml`.
- [ ] Decide **metadata-only sync** (sync progress, highlights, bookmarks, settings, habits; auto-bind when matching EPUB `sha256` exists locally) vs. **EPUB + cover blob sync**.
- [ ] Finalize Android `applicationId` and release keystore signing config in `android/app/build.gradle.kts`, and register release/debug SHA-1 & SHA-256 fingerprints in Google Cloud Console.
- [ ] Add OAuth redirect / App Link `<intent-filter>` in `android/app/src/main/AndroidManifest.xml` if using PKCE web OAuth flows.
- [ ] Plan Linux Desktop OAuth PKCE loopback support (e.g., `url_launcher` + localhost callback) if syncing between Android and Linux.

### 2. Sync Models, Timestamps & Conflict Resolution
- [ ] Add deletion tombstones (`deletedAt` + pending-deletes outbox) to `StorageService` for `removeBook`, `deleteAnnotation`, and `deleteBookmark` so offline deletes are not resurrected across devices.
- [ ] Update `StorageService.toggleFavorite`, `togglePinned`, and `recordReadingTime` to bump `Book.updatedAt`.
- [ ] Add `updatedAt` tracking to `ReaderSettings` (global & per-book), `ReadingHabits`, `AppThemeController`, user display name, and reading niches.
- [ ] Implement field-level merge rules for `ReadingHabits.dailyHistory` (`max(minutes)` per `YYYY-MM-DD`) and `yearlyFinishedBooks` (set union of book hashes) instead of whole-blob last-write-wins overwrites.
- [ ] Strip device-local filesystem paths (`Book.filePath`, `Book.coverUri`) from synced cloud payloads and re-bind local paths per device by `bookHash`.

### 3. Unified Sync Repository, Outbox & Optional Guest Merge UI
- [ ] Route `MainShell`, `LibraryScreen`, `HomeScreen`, `AnnotationsScreen`, and `SettingsSheet` mutations through a unified sync-aware repository/outbox queue (mirroring `ReaderScreen`'s `BookProgressRepository` seam).
- [ ] Implement first-login guest-to-signed-in merge logic so local books, highlights, bookmarks, habits, and settings merge cleanly on optional Google Sign-In.
- [ ] Add an optional **Account & Cloud Sync** card (Sign in with Google, manual sync trigger, last synced timestamp, sign out) inside `SettingsSheet`.
- [ ] Clean up or remove the legacy unreferenced `lib/screens/profile_screen.dart` card (`Folio Sync Active` offline stub) if replaced by the Settings account section.
