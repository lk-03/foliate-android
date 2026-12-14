import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';
import '../../models/search_result.dart';
import '../../models/toc_item.dart';
import 'epub_block_parser.dart';
import 'epub_cfi_codec.dart';

/// Metadata for a single spine document inside an EPUB archive.
class EpubSpineItem {
  final int index;
  final String idref;
  final String href;
  final String archivePath;
  final String mediaType;
  final int byteSize;
  final bool linear;

  const EpubSpineItem({
    required this.index,
    required this.idref,
    required this.href,
    required this.archivePath,
    required this.mediaType,
    required this.byteSize,
    this.linear = true,
  });

  Map<String, dynamic> toMap() => {
        'index': index,
        'idref': idref,
        'href': href,
        'archivePath': archivePath,
        'mediaType': mediaType,
        'byteSize': byteSize,
        'linear': linear,
      };

  factory EpubSpineItem.fromMap(Map<String, dynamic> map) => EpubSpineItem(
        index: map['index'] as int,
        idref: map['idref'] as String,
        href: map['href'] as String,
        archivePath: map['archivePath'] as String,
        mediaType: map['mediaType'] as String? ?? 'application/xhtml+xml',
        byteSize: map['byteSize'] as int? ?? 3000,
        linear: map['linear'] as bool? ?? true,
      );
}

/// Upfront structural metadata parsed from an EPUB on a worker Isolate.
class EpubPackageMetadata {
  final String title;
  final bool isFixedLayout;
  final String opfDir;
  final List<EpubSpineItem> spine;
  final List<TOCItem> toc;
  final List<String> cssArchivePaths;

  const EpubPackageMetadata({
    required this.title,
    required this.isFixedLayout,
    required this.opfDir,
    required this.spine,
    required this.toc,
    required this.cssArchivePaths,
  });

  int get totalBytes =>
      spine.fold<int>(0, (sum, item) => sum + (item.linear ? item.byteSize : 0));
}

/// Persistent worker-Isolate loader that parses OPF/spine/TOC upfront and
/// lazily decodes chapter XHTML & media assets on demand with an LRU memory
/// cache and optional temp-disk cache for large images.
class EpubIsolateLoader {
  final EpubPackageMetadata metadata;
  final Isolate? _isolate;
  final SendPort? _commandPort;
  final ReceivePort? _responsePort;
  final StreamSubscription<dynamic>? _responseSub;
  final Directory? _diskCacheDir;
  final Map<String, ArchiveFile>? _inlineFileIndex;

  int _nextRequestId = 1;
  final Map<int, Completer<dynamic>> _pending = {};
  bool _disposed = false;

  // Bounded LRU caches on the main isolate
  final LinkedHashMap<int, String> _chapterHtmlLru = LinkedHashMap();
  static const int _maxCachedChapters = 12;

  final LinkedHashMap<String, Uint8List> _assetBytesLru = LinkedHashMap();
  int _assetCacheBytes = 0;
  static const int _maxAssetCacheBytes = 24 * 1024 * 1024; // 24 MB
  static const int _diskCacheThresholdBytes = 256 * 1024; // 256 KB

  EpubIsolateLoader._(
    this.metadata,
    this._isolate,
    this._commandPort,
    this._responsePort,
    this._responseSub,
    this._diskCacheDir,
    this._inlineFileIndex,
  );

  /// Inspects EPUB bytes/path and returns parsed metadata + live worker loader.
  static Future<EpubIsolateLoader> open({
    required String bookHash,
    String? filePath,
    Uint8List? bytes,
    Directory? diskCacheRoot,
    bool forceIsolate = false,
  }) async {
    final validDiskPath = (filePath != null &&
            filePath.isNotEmpty &&
            !filePath.startsWith('assets/') &&
            File(filePath).existsSync())
        ? filePath
        : null;

    if (validDiskPath == null && (bytes == null || bytes.isEmpty)) {
      throw StateError('No readable EPUB filePath or bytes supplied.');
    }

    Directory? cacheDir;
    try {
      final root = diskCacheRoot ??
          await getTemporaryDirectory().timeout(const Duration(seconds: 2));
      cacheDir = Directory('${root.path}/epub_media_cache/$bookHash');
      if (!cacheDir.existsSync()) {
        cacheDir.createSync(recursive: true);
      }
    } catch (_) {
      cacheDir = null;
    }

    // In Flutter's fake-async test harness (`FLUTTER_TEST`), `Isolate.spawn` runs
    // on an OS thread outside `tester.pump()` scheduling unless `forceIsolate` is
    // explicitly requested by an Isolate unit test. In production, always spawn
    // the background worker Isolate.
    final isTestEnv = Platform.environment.containsKey('FLUTTER_TEST');
    if (!forceIsolate && isTestEnv) {
      final rawBytes = validDiskPath != null
          ? File(validDiskPath).readAsBytesSync()
          : bytes!;
      final archive = ZipDecoder().decodeBytes(rawBytes);
      final fileIndex = <String, ArchiveFile>{};
      for (final entry in archive) {
        if (entry.isFile) {
          fileIndex[normalizeArchivePath(entry.name).toLowerCase()] = entry;
        }
      }
      final metaMap = _parsePackageMetadataInWorker(fileIndex);
      return EpubIsolateLoader._(
        _decodeMetadata(metaMap),
        null,
        null,
        null,
        null,
        cacheDir,
        fileIndex,
      );
    }

    final initPort = ReceivePort();
    final responsePort = ReceivePort();

    final transferable =
        validDiskPath == null ? TransferableTypedData.fromList([bytes!]) : null;

    final isolate = await Isolate.spawn(
      _workerEntry,
      _WorkerInitParams(
        initPort: initPort.sendPort,
        responsePort: responsePort.sendPort,
        filePath: validDiskPath,
        transferableBytes: transferable,
      ),
    );

    final initResult = await initPort.first;
    initPort.close();

    if (initResult is Map && initResult['error'] != null) {
      responsePort.close();
      isolate.kill(priority: Isolate.immediate);
      throw StateError(initResult['error'].toString());
    }

    final initMap = initResult as Map<String, dynamic>;
    final commandPort = initMap['commandPort'] as SendPort;
    final metaMap = initMap['metadata'] as Map<String, dynamic>;
    final metadata = _decodeMetadata(metaMap);

    late final EpubIsolateLoader loader;
    final sub = responsePort.listen((message) {
      if (message is Map<String, dynamic>) {
        final id = message['id'] as int?;
        if (id == null) return;
        final completer = loader._pending.remove(id);
        if (completer == null || completer.isCompleted) return;
        if (message['error'] != null) {
          completer.completeError(StateError(message['error'].toString()));
        } else {
          completer.complete(message['result']);
        }
      }
    });

    loader = EpubIsolateLoader._(
      metadata,
      isolate,
      commandPort,
      responsePort,
      sub,
      cacheDir,
      null,
    );

    return loader;
  }

  /// Lazily loads raw XHTML for [spineIndex], using the bounded LRU cache.
  Future<String?> loadChapterHtml(int spineIndex) async {
    if (_disposed) return null;
    if (spineIndex < 0 || spineIndex >= metadata.spine.length) return null;

    final cached = _chapterHtmlLru.remove(spineIndex);
    if (cached != null) {
      _chapterHtmlLru[spineIndex] = cached;
      return cached;
    }

    final path = metadata.spine[spineIndex].archivePath;
    String? result;
    if (_inlineFileIndex != null) {
      final entry = _findWorkerFile(_inlineFileIndex, path);
      final raw = entry?.readBytes();
      if (raw != null) {
        result = utf8.decode(raw, allowMalformed: true);
      }
    } else {
      result = await _sendCommand<String?>('readText', {'path': path});
    }
    if (result != null && !_disposed) {
      _chapterHtmlLru[spineIndex] = result;
      while (_chapterHtmlLru.length > _maxCachedChapters) {
        _chapterHtmlLru.remove(_chapterHtmlLru.keys.first);
      }
    }
    return result;
  }

  /// Searches a single spine chapter inside the worker [Isolate] (or via
  /// [Isolate.run]) without blocking the UI thread or copying large XHTML back.
  Future<({String title, List<SearchResultItem> items})> searchChapter(
    int spineIndex, {
    required String query,
    bool matchCase = false,
    String? defaultTitle,
    bool forceIsolate = false,
  }) async {
    final trimmed = query.trim();
    if (_disposed ||
        trimmed.isEmpty ||
        spineIndex < 0 ||
        spineIndex >= metadata.spine.length) {
      return (title: defaultTitle ?? 'Chapter ${spineIndex + 1}', items: const <SearchResultItem>[]);
    }

    final spineItem = metadata.spine[spineIndex];
    final fallbackTitle = defaultTitle ?? 'Chapter ${spineIndex + 1}';

    if (_inlineFileIndex != null) {
      final html = await loadChapterHtml(spineIndex);
      if (html == null) {
        return (title: fallbackTitle, items: const <SearchResultItem>[]);
      }
      final res = forceIsolate
          ? await Isolate.run(
              () => _searchChapterRawHtml(
                spineIndex: spineIndex,
                rawHtml: html,
                href: spineItem.href,
                archivePath: spineItem.archivePath,
                defaultTitle: fallbackTitle,
                query: trimmed,
                matchCase: matchCase,
              ),
            )
          : _searchChapterRawHtml(
              spineIndex: spineIndex,
              rawHtml: html,
              href: spineItem.href,
              archivePath: spineItem.archivePath,
              defaultTitle: fallbackTitle,
              query: trimmed,
              matchCase: matchCase,
            );
      return _decodeSearchResult(res, fallbackTitle);
    }

    final rawMap = await _sendCommand<Map<String, dynamic>>(
      'searchChapter',
      {
        'spineIndex': spineIndex,
        'path': spineItem.archivePath,
        'href': spineItem.href,
        'defaultTitle': fallbackTitle,
        'query': trimmed,
        'matchCase': matchCase,
      },
    );
    return _decodeSearchResult(rawMap, fallbackTitle);
  }

  static ({String title, List<SearchResultItem> items}) _decodeSearchResult(
    Map<String, dynamic>? rawMap,
    String fallbackTitle,
  ) {
    if (rawMap == null) {
      return (title: fallbackTitle, items: const <SearchResultItem>[]);
    }
    final title = rawMap['title'] as String? ?? fallbackTitle;
    final rawItems = rawMap['items'] as List<dynamic>? ?? const [];
    final items = rawItems.whereType<Map<String, dynamic>>().map((m) {
      return SearchResultItem(
        cfi: m['cfi'] as String? ?? '',
        excerpt: SearchExcerpt(
          pre: m['pre'] as String? ?? '',
          match: m['match'] as String? ?? '',
          post: m['post'] as String? ?? '',
        ),
      );
    }).toList();
    return (title: title, items: items);
  }

  /// Lazily loads raw bytes for an internal asset (CSS, image, font) by archive path.
  Future<Uint8List?> loadAssetBytes(String archivePath) async {
    if (_disposed) return null;
    final normalized = normalizeArchivePath(archivePath);

    final memCached = _assetBytesLru.remove(normalized);
    if (memCached != null) {
      _assetBytesLru[normalized] = memCached;
      return memCached;
    }

    final diskFile = _diskFileForPath(normalized);
    if (diskFile != null && diskFile.existsSync()) {
      try {
        final bytes = await diskFile.readAsBytes();
        _putAssetInMemoryLru(normalized, bytes);
        return bytes;
      } catch (_) {}
    }

    Uint8List? bytes;
    if (_inlineFileIndex != null) {
      final entry = _findWorkerFile(_inlineFileIndex, normalized);
      final raw = entry?.readBytes();
      if (raw != null) {
        bytes = Uint8List.fromList(raw);
      }
    } else {
      final transferable = await _sendCommand<TransferableTypedData?>(
        'readBytes',
        {'path': normalized},
      );
      if (transferable != null) {
        bytes = transferable.materialize().asUint8List();
      }
    }
    if (bytes == null || _disposed) return null;

    if (bytes.length >= _diskCacheThresholdBytes && diskFile != null) {
      try {
        await diskFile.writeAsBytes(bytes, flush: false);
      } catch (_) {}
    }
    _putAssetInMemoryLru(normalized, bytes);
    return bytes;
  }

  /// Resolves an [href] relative to a chapter's archive path (e.g., `OEBPS/ch1.xhtml`).
  String resolveRelativePath(String baseArchivePath, String relativeHref) {
    final cleanHref = relativeHref.split('#').first.split('?').first.trim();
    if (cleanHref.isEmpty) return baseArchivePath;
    final decoded = Uri.decodeComponent(cleanHref);
    if (decoded.startsWith('/')) {
      return normalizeArchivePath(decoded.substring(1));
    }
    final dir = baseArchivePath.contains('/')
        ? baseArchivePath.substring(0, baseArchivePath.lastIndexOf('/') + 1)
        : '';
    return normalizeArchivePath('$dir$decoded');
  }

  File? _diskFileForPath(String normalizedPath) {
    final dir = _diskCacheDir;
    if (dir == null) return null;
    final key = sha1.convert(utf8.encode(normalizedPath)).toString();
    return File('${dir.path}/$key.bin');
  }

  void _putAssetInMemoryLru(String key, Uint8List bytes) {
    if (bytes.length > _maxAssetCacheBytes ~/ 2) return;
    _assetBytesLru[key] = bytes;
    _assetCacheBytes += bytes.length;
    while (_assetCacheBytes > _maxAssetCacheBytes &&
        _assetBytesLru.isNotEmpty) {
      final oldestKey = _assetBytesLru.keys.first;
      final removed = _assetBytesLru.remove(oldestKey);
      if (removed != null) {
        _assetCacheBytes -= removed.length;
      }
    }
  }

  Future<T?> _sendCommand<T>(String op, Map<String, dynamic> args) async {
    if (_disposed || _commandPort == null) return null;
    final id = _nextRequestId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    _commandPort.send({'id': id, 'op': op, ...args});
    final res = await completer.future;
    return res as T?;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.complete(null);
      }
    }
    _pending.clear();
    _chapterHtmlLru.clear();
    _assetBytesLru.clear();
    _assetCacheBytes = 0;
    try {
      _commandPort?.send({'op': 'dispose'});
    } catch (_) {}
    await _responseSub?.cancel();
    _responsePort?.close();
    _isolate?.kill(priority: Isolate.immediate);
  }

  /// Normalizes archive paths, collapsing `.` and `..` segments.
  static String normalizeArchivePath(String raw) {
    final parts = raw.replaceAll('\\', '/').split('/');
    final stack = <String>[];
    for (final part in parts) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (stack.isNotEmpty) stack.removeLast();
      } else {
        stack.add(part);
      }
    }
    return stack.join('/');
  }

  static EpubPackageMetadata _decodeMetadata(Map<String, dynamic> map) {
    final spineRaw = (map['spine'] as List<dynamic>? ?? const []);
    final tocJsonList = (map['tocJson'] as List<dynamic>? ?? const []);
    return EpubPackageMetadata(
      title: map['title'] as String? ?? 'Untitled Book',
      isFixedLayout: map['isFixedLayout'] as bool? ?? false,
      opfDir: map['opfDir'] as String? ?? '',
      spine: spineRaw
          .whereType<Map<String, dynamic>>()
          .map(EpubSpineItem.fromMap)
          .toList(),
      toc: tocJsonList
          .whereType<String>()
          .map(TOCItem.fromJson)
          .toList(),
      cssArchivePaths:
          (map['cssArchivePaths'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
    );
  }
}

class _WorkerInitParams {
  final SendPort initPort;
  final SendPort responsePort;
  final String? filePath;
  final TransferableTypedData? transferableBytes;

  const _WorkerInitParams({
    required this.initPort,
    required this.responsePort,
    this.filePath,
    this.transferableBytes,
  });
}

void _workerEntry(_WorkerInitParams params) {
  final commandPort = ReceivePort();
  InputFileStream? fileStream;
  Archive? archive;
  final Map<String, ArchiveFile> fileIndex = {};

  try {
    if (params.filePath != null) {
      fileStream = InputFileStream(params.filePath!);
      archive = ZipDecoder().decodeStream(fileStream);
    } else if (params.transferableBytes != null) {
      final bytes = params.transferableBytes!.materialize().asUint8List();
      archive = ZipDecoder().decodeBytes(bytes);
    } else {
      throw StateError('No archive input provided to worker Isolate.');
    }

    for (final entry in archive) {
      if (entry.isFile) {
        final key = EpubIsolateLoader.normalizeArchivePath(entry.name)
            .toLowerCase();
        fileIndex[key] = entry;
      }
    }

    final metadataMap = _parsePackageMetadataInWorker(fileIndex);
    params.initPort.send({
      'commandPort': commandPort.sendPort,
      'metadata': metadataMap,
    });
  } catch (e) {
    fileStream?.closeSync();
    commandPort.close();
    params.initPort.send({'error': e.toString()});
    return;
  }

  commandPort.listen((msg) {
    if (msg is! Map) return;
    final op = msg['op'] as String?;
    if (op == 'dispose') {
      fileStream?.closeSync();
      commandPort.close();
      return;
    }

    final id = msg['id'] as int?;
    final rawPath = msg['path'] as String?;
    if (id == null || rawPath == null) return;

    try {
      final normalized =
          EpubIsolateLoader.normalizeArchivePath(rawPath).toLowerCase();
      final entry = fileIndex[normalized];
      if (entry == null) {
        params.responsePort.send({'id': id, 'result': null});
        return;
      }

      final bytes = entry.readBytes();
      if (bytes == null) {
        params.responsePort.send({'id': id, 'result': null});
        return;
      }

      if (op == 'readText') {
        final text = utf8.decode(bytes, allowMalformed: true);
        params.responsePort.send({'id': id, 'result': text});
      } else if (op == 'readBytes') {
        params.responsePort.send({
          'id': id,
          'result': TransferableTypedData.fromList([bytes]),
        });
      } else if (op == 'searchChapter') {
        final text = utf8.decode(bytes, allowMalformed: true);
        final res = _searchChapterRawHtml(
          spineIndex: msg['spineIndex'] as int? ?? 0,
          rawHtml: text,
          href: msg['href'] as String? ?? '',
          archivePath: rawPath,
          defaultTitle: msg['defaultTitle'] as String? ?? 'Chapter',
          query: msg['query'] as String? ?? '',
          matchCase: msg['matchCase'] as bool? ?? false,
        );
        params.responsePort.send({'id': id, 'result': res});
      }
    } catch (e) {
      params.responsePort.send({'id': id, 'error': e.toString()});
    }
  });
}

ArchiveFile? _findWorkerFile(
  Map<String, ArchiveFile> index,
  String path,
) {
  return index[EpubIsolateLoader.normalizeArchivePath(path).toLowerCase()];
}

Map<String, dynamic> _parsePackageMetadataInWorker(
  Map<String, ArchiveFile> fileIndex,
) {
  String? opfPath;
  final containerFile = _findWorkerFile(fileIndex, 'META-INF/container.xml');
  if (containerFile != null) {
    final bytes = containerFile.readBytes();
    if (bytes != null) {
      final content = utf8.decode(bytes, allowMalformed: true);
      final doc = XmlDocument.parse(content);
      opfPath = doc.findAllElements('rootfile').firstOrNull?.getAttribute('full-path');
    }
  }

  if (opfPath == null || opfPath.isEmpty) {
    for (final entry in fileIndex.entries) {
      if (entry.key.endsWith('.opf')) {
        opfPath = entry.value.name;
        break;
      }
    }
  }

  if (opfPath == null) {
    throw StateError('Invalid EPUB: missing OPF package document.');
  }

  final opfFile = _findWorkerFile(fileIndex, opfPath);
  if (opfFile == null) {
    throw StateError('Invalid EPUB: OPF file "$opfPath" missing.');
  }

  final opfBytes = opfFile.readBytes();
  if (opfBytes == null) {
    throw StateError('Invalid EPUB: unable to read OPF bytes.');
  }
  final opfDoc = XmlDocument.parse(utf8.decode(opfBytes, allowMalformed: true));
  final opfDir = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
      : '';

  final title = opfDoc.descendants
          .whereType<XmlElement>()
          .where((el) => el.name.local.toLowerCase() == 'title')
          .map((el) => el.innerText.trim())
          .where((t) => t.isNotEmpty)
          .firstOrNull ??
      'Untitled Book';

  var isFixedLayout = false;
  for (final meta in opfDoc.findAllElements('meta')) {
    final prop = meta.getAttribute('property')?.toLowerCase() ?? '';
    final name = meta.getAttribute('name')?.toLowerCase() ?? '';
    final content = meta.getAttribute('content')?.toLowerCase() ?? '';
    final text = meta.innerText.trim().toLowerCase();
    if ((prop == 'rendition:layout' && text == 'pre-paginated') ||
        (name == 'fixed-layout' && content == 'true')) {
      isFixedLayout = true;
      break;
    }
  }

  final manifestById = <String, ({String href, String mediaType, String props})>{};
  final cssPaths = <String>[];
  String? navHref;
  String? ncxHref;

  final manifest = opfDoc.findAllElements('manifest').firstOrNull;
  if (manifest != null) {
    for (final item in manifest.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      final mediaType = item.getAttribute('media-type') ?? '';
      final props = item.getAttribute('properties') ?? '';
      if (id == null || href == null) continue;
      manifestById[id] = (href: href, mediaType: mediaType, props: props);

      if (mediaType.toLowerCase() == 'text/css') {
        cssPaths.add(
          EpubIsolateLoader.normalizeArchivePath(opfDir + Uri.decodeComponent(href)),
        );
      }
      if (props.split(' ').contains('nav')) {
        navHref = href;
      }
      if (mediaType == 'application/x-dtbncx+xml') {
        ncxHref = href;
      }
    }
  }

  final toc = _extractWorkerToc(
    fileIndex: fileIndex,
    opfDir: opfDir,
    navHref: navHref,
    ncxHref: ncxHref,
  );

  // Map normalized href -> label for spine title fallback
  final tocLabels = <String, String>{};
  void collectTocLabels(List<TOCItem> items) {
    for (final item in items) {
      final href = item.href;
      if (href != null && href.isNotEmpty) {
        final clean = EpubIsolateLoader.normalizeArchivePath(
          opfDir + Uri.decodeComponent(href.split('#').first),
        ).toLowerCase();
        tocLabels.putIfAbsent(clean, () => item.label);
      }
      if (item.subitems.isNotEmpty) {
        collectTocLabels(item.subitems);
      }
    }
  }

  collectTocLabels(toc);

  final spineItems = <Map<String, dynamic>>[];
  final spine = opfDoc.findAllElements('spine').firstOrNull;
  if (spine != null) {
    var idx = 0;
    for (final itemref in spine.findAllElements('itemref')) {
      final idref = itemref.getAttribute('idref');
      if (idref == null) continue;
      final manifestEntry = manifestById[idref];
      if (manifestEntry == null) continue;

      final archivePath = EpubIsolateLoader.normalizeArchivePath(
        opfDir + Uri.decodeComponent(manifestEntry.href.split('#').first),
      );
      final file = _findWorkerFile(fileIndex, archivePath);
      if (file == null) continue;

      final linearAttr = itemref.getAttribute('linear')?.toLowerCase();
      final linear = linearAttr != 'no';

      spineItems.add(
        EpubSpineItem(
          index: idx,
          idref: idref,
          href: manifestEntry.href,
          archivePath: archivePath,
          mediaType: manifestEntry.mediaType,
          byteSize: file.size > 0 ? file.size : 3000,
          linear: linear,
        ).toMap(),
      );
      idx++;
    }
  }

  // Enrich TOC with canonical digital/print page estimates based on spine byte sizes.
  final enrichedToc = _enrichWorkerTocPages(toc, spineItems, opfDir);

  return {
    'title': title,
    'isFixedLayout': isFixedLayout,
    'opfDir': opfDir,
    'spine': spineItems,
    'tocJson': enrichedToc.map((t) => t.toJson()).toList(),
    'cssArchivePaths': cssPaths,
  };
}

List<TOCItem> _enrichWorkerTocPages(
  List<TOCItem> items,
  List<Map<String, dynamic>> spineItems,
  String opfDir,
) {
  if (items.isEmpty || spineItems.isEmpty) return items;

  var runningDigital = 0;
  var runningPrint = 0;
  final pathStartPages = <String, ({int digital, int print})>{};

  for (final s in spineItems) {
    final linear = s['linear'] as bool? ?? true;
    final byteSize = s['byteSize'] as int? ?? 3000;
    final archivePath = (s['archivePath'] as String? ?? '').toLowerCase();
    pathStartPages[archivePath] = (
      digital: runningDigital + 1,
      print: runningPrint + 1,
    );
    if (linear && byteSize > 0) {
      runningDigital += (byteSize / 1500).round().clamp(1, 5000);
      runningPrint += (byteSize / 2000).round().clamp(1, 5000);
    }
  }

  TOCItem enrich(TOCItem item, int depth) {
    int? digitalPage = item.digitalPageNumber;
    int? printPage = item.printPageNumber;
    if (item.href != null && item.href!.isNotEmpty) {
      final clean = EpubIsolateLoader.normalizeArchivePath(
        opfDir + Uri.decodeComponent(item.href!.split('#').first),
      ).toLowerCase();
      final match = pathStartPages[clean];
      if (match != null) {
        digitalPage ??= match.digital;
        printPage ??= match.print;
      }
    }
    final subs = item.subitems.map((c) => enrich(c, depth + 1)).toList();
    return item.copyWith(
      depth: depth,
      pageNumber: digitalPage ?? printPage,
      digitalPageNumber: digitalPage,
      printPageNumber: printPage,
      subitems: subs,
    );
  }

  return items.map((t) => enrich(t, 0)).toList();
}

List<TOCItem> _extractWorkerToc({
  required Map<String, ArchiveFile> fileIndex,
  required String opfDir,
  String? navHref,
  String? ncxHref,
}) {
  if (navHref != null) {
    final navPath = EpubIsolateLoader.normalizeArchivePath(
      opfDir + Uri.decodeComponent(navHref),
    );
    final navFile = _findWorkerFile(fileIndex, navPath);
    if (navFile != null) {
      try {
        final bytes = navFile.readBytes();
        if (bytes != null) {
          final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
          final navDir = navPath.contains('/')
              ? navPath.substring(0, navPath.lastIndexOf('/') + 1)
              : '';
          final tocNav = doc.findAllElements('nav').firstWhere(
                (n) =>
                    (n.getAttribute('epub:type') ?? n.getAttribute('type') ?? '')
                        .toLowerCase()
                        .contains('toc'),
                orElse: () => doc.findAllElements('nav').first,
              );
          final rootOl = tocNav.findElements('ol').firstOrNull;
          if (rootOl != null) {
            final parsed = _parseNavOl(rootOl, navDir, opfDir, 0);
            if (parsed.isNotEmpty) return parsed;
          }
        }
      } catch (_) {}
    }
  }

  if (ncxHref != null) {
    final ncxPath = EpubIsolateLoader.normalizeArchivePath(
      opfDir + Uri.decodeComponent(ncxHref),
    );
    final ncxFile = _findWorkerFile(fileIndex, ncxPath);
    if (ncxFile != null) {
      try {
        final bytes = ncxFile.readBytes();
        if (bytes != null) {
          final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
          final ncxDir = ncxPath.contains('/')
              ? ncxPath.substring(0, ncxPath.lastIndexOf('/') + 1)
              : '';
          final navMap = doc.findAllElements('navMap').firstOrNull;
          if (navMap != null) {
            final items = navMap
                .findElements('navPoint')
                .map((np) => _parseNavPoint(np, ncxDir, opfDir, 0))
                .whereType<TOCItem>()
                .toList();
            if (items.isNotEmpty) return items;
          }
        }
      } catch (_) {}
    }
  }

  return const [];
}

List<TOCItem> _parseNavOl(
  XmlElement ol,
  String navDir,
  String opfDir,
  int depth,
) {
  final items = <TOCItem>[];
  for (final li in ol.findElements('li')) {
    final anchor = li.findElements('a').firstOrNull ??
        li.findElements('span').firstOrNull;
    final label = _cleanText(anchor?.innerText ?? '');
    final rawHref = anchor?.getAttribute('href');
    final subOl = li.findElements('ol').firstOrNull;
    final subs = subOl != null ? _parseNavOl(subOl, navDir, opfDir, depth + 1) : const <TOCItem>[];
    if (label.isNotEmpty && (rawHref != null || subs.isNotEmpty)) {
      items.add(
        TOCItem(
          label: label,
          href: rawHref != null ? _rebaseHref(rawHref, navDir, opfDir) : null,
          depth: depth,
          subitems: subs,
        ),
      );
    }
  }
  return items;
}

TOCItem? _parseNavPoint(
  XmlElement np,
  String ncxDir,
  String opfDir,
  int depth,
) {
  final label = _cleanText(
    np
            .findElements('navLabel')
            .firstOrNull
            ?.findElements('text')
            .firstOrNull
            ?.innerText ??
        '',
  );
  final rawSrc =
      np.findElements('content').firstOrNull?.getAttribute('src');
  if (label.isEmpty || rawSrc == null) return null;

  final subs = np
      .findElements('navPoint')
      .map((c) => _parseNavPoint(c, ncxDir, opfDir, depth + 1))
      .whereType<TOCItem>()
      .toList();

  return TOCItem(
    label: label,
    href: _rebaseHref(rawSrc, ncxDir, opfDir),
    depth: depth,
    subitems: subs,
  );
}

String _rebaseHref(String rawHref, String baseDir, String opfDir) {
  if (rawHref.startsWith('#') || rawHref.contains('://')) return rawHref;
  final parts = rawHref.split('#');
  final full = EpubIsolateLoader.normalizeArchivePath(
    baseDir + Uri.decodeComponent(parts.first),
  );
  final rel = (opfDir.isNotEmpty && full.startsWith(opfDir))
      ? full.substring(opfDir.length)
      : full;
  return parts.length > 1 ? '$rel#${parts.sublist(1).join('#')}' : rel;
}

String _cleanText(String raw) {
  return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
}

Map<String, dynamic> _searchChapterRawHtml({
  required int spineIndex,
  required String rawHtml,
  required String href,
  required String archivePath,
  required String defaultTitle,
  required String query,
  required bool matchCase,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) {
    return {'title': defaultTitle, 'items': const <Map<String, dynamic>>[]};
  }

  final chapter = EpubBlockParser.parse(
    spineIndex: spineIndex,
    rawHtml: rawHtml,
    href: href,
    archivePath: archivePath,
    defaultTitle: defaultTitle,
  );
  final needle = matchCase ? trimmed : trimmed.toLowerCase();
  final items = <Map<String, dynamic>>[];

  void scanText(String text, List<int> domPath, int baseOffset) {
    if (text.isEmpty) return;
    final hay = matchCase ? text : text.toLowerCase();
    var cursor = 0;
    while (true) {
      final found = hay.indexOf(needle, cursor);
      if (found < 0) break;
      final preStart = (found - 32).clamp(0, text.length);
      final postEnd = (found + trimmed.length + 48).clamp(0, text.length);
      items.add({
        'cfi': EpubCfiCodec.encode(
          spineIndex: spineIndex,
          domPath: domPath,
          charOffset: baseOffset + found,
        ),
        'pre': (preStart > 0 ? '...' : '') + text.substring(preStart, found),
        'match': text.substring(found, found + trimmed.length),
        'post': text.substring(found + trimmed.length, postEnd) +
            (postEnd < text.length ? '...' : ''),
      });
      cursor = found + trimmed.length;
    }
  }

  for (final block in chapter.blocks) {
    if (block is EpubTextBlock) {
      scanText(block.plainText, block.domPath, block.startCharOffset);
    } else if (block is EpubListBlock) {
      for (final item in block.items) {
        final itemStart = item.runs.isNotEmpty
            ? item.runs.first.startCharOffset
            : block.startCharOffset;
        scanText(item.plainText, block.domPath, itemStart);
      }
    } else if (block is EpubTableBlock) {
      for (final row in block.rows) {
        for (final cell in row.cells) {
          final cellStart = cell.runs.isNotEmpty
              ? cell.runs.first.startCharOffset
              : block.startCharOffset;
          scanText(cell.plainText, block.domPath, cellStart);
        }
      }
    }
  }

  return {'title': chapter.title, 'items': items};
}
