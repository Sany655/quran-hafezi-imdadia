import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/surah.dart';
import '../models/juz.dart';
import '../models/ayah.dart';
import '../models/word_wbw.dart';
import '../models/bookmark.dart';
import 'legacy_user_data_validator.dart';

class QuranDbHelper {
  static final QuranDbHelper instance = QuranDbHelper._init();
  static Database? _database;
  static Database? _userDatabase;
  static Future<Database>? _initDbFuture;

  static const int kDatabaseVersion = 1;
  static const String _legacyUserDataMigration = 'legacy_user_data_v1';

  // In-memory static caches for instant zero-lag page navigation
  static List<Surah>? _cachedSurahs;
  static List<Juz>? _cachedJuz;
  static Map<int, Map<String, dynamic>>? _cachedPagesInfo;

  // Sliding-window LRU cache for per-page ayahs (±2 adjacent page prefetch)
  static const int _maxCachedAyahPages = 12;
  static final Map<int, List<Ayah>> _cachedPageAyahs = {};
  static final Map<int, Future<List<Ayah>>> _inFlightPageAyahs = {};

  QuranDbHelper._init();

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    _initDbFuture ??= _initDB('quran_navigation.db');
    _database = await _initDbFuture!;
    return _database!;
  }

  Future<Database> get _userDataDatabase async {
    await database;
    return _userDatabase!;
  }

  Future<void> _copyAssetDb(String path) async {
    await Directory(dirname(path)).create(recursive: true);
    ByteData data = await rootBundle.load('data/quran_navigation.db');
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    await File(path).writeAsBytes(bytes, flush: true);
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    final exists = await databaseExists(path);
    if (!exists) {
      debugPrint('Database file does not exist, copying from assets...');
      await _copyAssetDb(path);
    }

    var db = await openDatabase(path, readOnly: false);

    final userDataPath = join(dbPath, 'quran_user_data.db');
    final userDb = await openDatabase(
      userDataPath,
      version: 1,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE bookmarks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            page_number INTEGER NOT NULL UNIQUE,
            surah_name TEXT NOT NULL,
            juz_number INTEGER NOT NULL,
            created_at TEXT NOT NULL
          );
        ''');
        await database.execute('''
          CREATE TABLE last_read (
            id INTEGER PRIMARY KEY,
            page_number INTEGER NOT NULL,
            surah_name TEXT NOT NULL,
            updated_at TEXT NOT NULL
          );
        ''');
        await database.execute('''
          CREATE TABLE schema_migrations (
            migration_id TEXT PRIMARY KEY,
            applied_at TEXT NOT NULL
          );
        ''');
      },
    );
    _userDatabase = userDb;

    await _migrateLegacyUserData(db, userDb);

    final vRes = await db.rawQuery('PRAGMA user_version');
    final currentVersion = Sqflite.firstIntValue(vRes) ?? 0;
    if (currentVersion < kDatabaseVersion) {
      debugPrint('Old database version ($currentVersion < $kDatabaseVersion), upgrading...');
      await db.close();
      await deleteDatabase(path);
      await _copyAssetDb(path);
      db = await openDatabase(path, readOnly: false);
      await db.execute('PRAGMA user_version = $kDatabaseVersion;');
    }

    return db;
  }

  Future<void> _migrateLegacyUserData(Database legacyDb, Database userDb) async {
    final applied = await userDb.query(
      'schema_migrations',
      where: 'migration_id = ?',
      whereArgs: [_legacyUserDataMigration],
      limit: 1,
    );
    if (applied.isNotEmpty) return;

    final bookmarksExist = await _tableExists(legacyDb, 'bookmarks');
    final lastReadExists = await _tableExists(legacyDb, 'last_read');
    final legacyBookmarks =
        bookmarksExist ? await legacyDb.query('bookmarks') : <Map<String, Object?>>[];
    final legacyLastRead = lastReadExists
        ? await legacyDb.query('last_read', where: 'id = ?', whereArgs: [1], limit: 1)
        : <Map<String, Object?>>[];
    final validBookmarks = LegacyUserDataValidator.validBookmarks(legacyBookmarks);
    final validLastRead = LegacyUserDataValidator.validLastRead(legacyLastRead);
    final skippedBookmarks = legacyBookmarks.length - validBookmarks.length;

    await userDb.transaction((transaction) async {
      final alreadyApplied = await transaction.query(
        'schema_migrations',
        where: 'migration_id = ?',
        whereArgs: [_legacyUserDataMigration],
        limit: 1,
      );
      if (alreadyApplied.isNotEmpty) return;

      final initialBookmarkCount = Sqflite.firstIntValue(
        await transaction.rawQuery('SELECT COUNT(*) FROM bookmarks'),
      );
      if (initialBookmarkCount == null) {
        throw StateError('Could not verify the initial bookmark count.');
      }
      for (final bookmark in validBookmarks) {
        await transaction.insert('bookmarks', bookmark);
      }
      if (validLastRead != null) {
        await transaction.insert('last_read', validLastRead);
      }

      final finalBookmarkCount = Sqflite.firstIntValue(
        await transaction.rawQuery('SELECT COUNT(*) FROM bookmarks'),
      );
      if (finalBookmarkCount == null) {
        throw StateError('Could not verify the migrated bookmark count.');
      }
      if (finalBookmarkCount != initialBookmarkCount + validBookmarks.length) {
        throw StateError('Legacy bookmark migration did not copy every valid bookmark.');
      }
      if (validLastRead != null) {
        final copiedLastRead = await transaction.query(
          'last_read',
          where: 'id = ?',
          whereArgs: [1],
          limit: 1,
        );
        if (copiedLastRead.length != 1 ||
            copiedLastRead.first['page_number'] != validLastRead['page_number'] ||
            copiedLastRead.first['surah_name'] != validLastRead['surah_name'] ||
            copiedLastRead.first['updated_at'] != validLastRead['updated_at']) {
          throw StateError('Legacy last-read migration verification failed.');
        }
      }
      await transaction.insert('schema_migrations', {
        'migration_id': _legacyUserDataMigration,
        'applied_at': DateTime.now().toIso8601String(),
      });
    });

    if (skippedBookmarks > 0) {
      debugPrint('Skipped $skippedBookmarks invalid legacy bookmark(s) during migration.');
    }
    if (legacyLastRead.isNotEmpty && validLastRead == null) {
      debugPrint('Skipped invalid legacy last-read state during migration.');
    }
  }

  Future<bool> _tableExists(Database database, String tableName) async {
    final result = await database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableName],
    );
    return result.isNotEmpty;
  }

  // 1. Fetch all Surahs (with in-memory cache)
  Future<List<Surah>> getAllSurahs() async {
    if (_cachedSurahs != null && _cachedSurahs!.isNotEmpty) {
      return _cachedSurahs!;
    }
    final db = await database;
    final maps = await db.query('surahs', orderBy: 'id ASC');
    _cachedSurahs = maps.map((e) => Surah.fromMap(e)).toList();
    return _cachedSurahs!;
  }

  // 2. Fetch all Juz (with in-memory cache)
  Future<List<Juz>> getAllJuz() async {
    if (_cachedJuz != null && _cachedJuz!.isNotEmpty) {
      return _cachedJuz!;
    }
    final db = await database;
    final maps = await db.query('juz', orderBy: 'id ASC');
    _cachedJuz = maps.map((e) => Juz.fromMap(e)).toList();
    return _cachedJuz!;
  }

  // 3. Fetch Surah by ID
  Future<Surah?> getSurah(int surahId) async {
    final surahs = await getAllSurahs();
    final matches = surahs.where((s) => s.id == surahId);
    if (matches.isNotEmpty) return matches.first;
    return null;
  }

  // 3b. Fetch all Page Mappings (with in-memory cache)
  Future<Map<int, Map<String, dynamic>>> getAllPagesInfo() async {
    if (_cachedPagesInfo != null && _cachedPagesInfo!.isNotEmpty) {
      return _cachedPagesInfo!;
    }
    final db = await database;
    final maps = await db.query('pages');
    Map<int, Map<String, dynamic>> result = {};
    for (var m in maps) {
      final p = m['page_number'] as int;
      result[p] = m;
    }
    _cachedPagesInfo = result;
    return _cachedPagesInfo!;
  }

  Future<Map<String, dynamic>?> getPageInfo(int pageNumber) async {
    final allPages = await getAllPagesInfo();
    return allPages[pageNumber];
  }

  Future<int?> getPageForAyah(int surahId, int ayahNumber) async {
    final db = await database;
    final rows = await db.query(
      'ayahs',
      columns: ['page_number'],
      where: 'surah_id = ? AND ayah_number = ?',
      whereArgs: [surahId, ayahNumber],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final page = rows.first['page_number'];
    return page is int ? page : int.tryParse(page?.toString() ?? '');
  }

  // 4. Fetch Ayahs for a Page with Translations & Word-by-Word (with LRU sliding cache)
  Future<List<Ayah>> getAyahsForPage(int pageNumber) {
    if (pageNumber < 1 || pageNumber > 612) return Future.value([]);

    final cached = _cachedPageAyahs.remove(pageNumber);
    if (cached != null) {
      // Refresh LRU position
      _cachedPageAyahs[pageNumber] = cached;
      return Future.value(cached);
    }

    final inFlight = _inFlightPageAyahs[pageNumber];
    if (inFlight != null) return inFlight;

    final future = _fetchAyahsForPageFromDb(pageNumber).then((ayahs) {
      if (ayahs.isNotEmpty) {
        _cachedPageAyahs.remove(pageNumber);
        _cachedPageAyahs[pageNumber] = ayahs;
        while (_cachedPageAyahs.length > _maxCachedAyahPages) {
          _cachedPageAyahs.remove(_cachedPageAyahs.keys.first);
        }
      }
      return ayahs;
    }).whenComplete(() {
      _inFlightPageAyahs.remove(pageNumber);
    });

    _inFlightPageAyahs[pageNumber] = future;
    return future;
  }

  /// Preloads up to [radius] pages ahead and behind [centerPage] sequentially
  /// so sliding/opening study sheet on adjacent pages has zero DB wait.
  Future<void> prefetchAdjacentPages(int centerPage, {int radius = 2}) async {
    final targets = <int>[];
    for (int offset = 1; offset <= radius; offset++) {
      final next = centerPage + offset;
      final prev = centerPage - offset;
      if (next <= 612 && !_cachedPageAyahs.containsKey(next)) targets.add(next);
      if (prev >= 1 && !_cachedPageAyahs.containsKey(prev)) targets.add(prev);
    }
    for (final p in targets) {
      await getAyahsForPage(p);
    }
  }

  Future<List<Ayah>> _fetchAyahsForPageFromDb(int pageNumber) async {
    try {
      final db = await database;

      // 1. Fetch verse keys for this page from pages table
      final pageMaps = await db.query(
        'pages',
        where: 'page_number = ?',
        whereArgs: [pageNumber],
        limit: 1,
      );

      List<String> vks = [];
      if (pageMaps.isNotEmpty) {
        final verseKeysStr = pageMaps.first['verse_keys'] as String?;
        if (verseKeysStr != null && verseKeysStr.trim().isNotEmpty) {
          vks = verseKeysStr.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
        }
      }

      List<Map<String, dynamic>> ayahMaps = [];

      if (vks.isNotEmpty) {
        final placeholders = List.filled(vks.length, '?').join(',');
        ayahMaps = await db.rawQuery('''
          SELECT a.*, s.name_bn as surah_name_bn
          FROM ayahs a
          LEFT JOIN surahs s ON s.id = a.surah_id
          WHERE a.verse_key IN ($placeholders)
        ''', vks);
      } else {
        // Fallback 1: Query by ayahs.page_number
        ayahMaps = await db.rawQuery('''
          SELECT a.*, s.name_bn as surah_name_bn
          FROM ayahs a
          LEFT JOIN surahs s ON s.id = a.surah_id
          WHERE a.page_number = ?
          ORDER BY a.id ASC
        ''', [pageNumber]);

        if (ayahMaps.isNotEmpty) {
          vks = ayahMaps.map((m) => m['verse_key'] as String).toList();
        } else if (pageMaps.isNotEmpty) {
          // Fallback 2: Query by start_surah_id/start_ayah_number to end_surah_id/end_ayah_number
          final p = pageMaps.first;
          final sSid = (p['start_surah_id'] ?? 1) as int;
          final sAid = (p['start_ayah_number'] ?? 1) as int;
          final eSid = (p['end_surah_id'] ?? sSid) as int;
          final eAid = (p['end_ayah_number'] ?? sAid) as int;

          if (sSid == eSid) {
            ayahMaps = await db.rawQuery('''
              SELECT a.*, s.name_bn as surah_name_bn
              FROM ayahs a
              LEFT JOIN surahs s ON s.id = a.surah_id
              WHERE a.surah_id = ? AND a.ayah_number >= ? AND a.ayah_number <= ?
              ORDER BY a.ayah_number ASC
            ''', [sSid, sAid, eAid]);
          } else {
            ayahMaps = await db.rawQuery('''
              SELECT a.*, s.name_bn as surah_name_bn
              FROM ayahs a
              LEFT JOIN surahs s ON s.id = a.surah_id
              WHERE (a.surah_id = ? AND a.ayah_number >= ?)
                 OR (a.surah_id = ? AND a.ayah_number <= ?)
                 OR (a.surah_id > ? AND a.surah_id < ?)
              ORDER BY a.id ASC
            ''', [sSid, sAid, eSid, eAid, sSid, eSid]);
          }
          vks = ayahMaps.map((m) => m['verse_key'] as String).toList();
        }
      }

      if (ayahMaps.isEmpty) return [];

      final Map<String, Ayah> ayahsByVk = {};
      for (var m in ayahMaps) {
        final a = Ayah.fromMap(m);
        a.surahNameBn = m['surah_name_bn'] as String?;
        ayahsByVk[a.verseKey] = a;
      }

      final List<Ayah> ayahs = [];
      for (var vk in vks) {
        if (ayahsByVk.containsKey(vk)) {
          ayahs.add(ayahsByVk[vk]!);
        }
      }
      for (var a in ayahsByVk.values) {
        if (!ayahs.contains(a)) {
          ayahs.add(a);
        }
      }

      if (ayahs.isEmpty) return [];

      // Query translations
      final conditions = List.filled(ayahs.length, '(surah_id = ? AND ayah_number = ?)').join(' OR ');
      final List<dynamic> params = [];
      for (var a in ayahs) {
        params.add(a.surahId);
        params.add(a.ayahNumber);
      }

      final transMaps = await db.rawQuery(
        'SELECT surah_id, ayah_number, edition, text_bn FROM translations WHERE $conditions',
        params,
      );

      for (var t in transMaps) {
        final sid = (t['surah_id'] as int?) ?? 0;
        final an = (t['ayah_number'] as int?) ?? 0;
        final vk = '$sid:$an';
        final a = ayahsByVk[vk];
        if (a != null) {
          if (t['edition'] == 'taisirul') {
            a.translationTaisirul = t['text_bn'] as String?;
          } else if (t['edition'] == 'tawzeehul') {
            a.translationTawzeehul = t['text_bn'] as String?;
          } else if (t['edition'] == 'shafi') {
            a.translationShafi = t['text_bn'] as String?;
          } else if (t['edition'] == 'zakaria') {
            a.translationZakaria = t['text_bn'] as String?;
          }
        }
      }

      // Query Word-by-Word data (including id)
      final wordMaps = await db.rawQuery(
        'SELECT id, surah_id, ayah_number, position, text_arabic, meaning_bn FROM words_wbw WHERE $conditions ORDER BY surah_id, ayah_number, position ASC',
        params,
      );

      final Map<String, List<WordWbw>> wordsByVk = {};
      for (var w in wordMaps) {
        final sid = (w['surah_id'] as int?) ?? 0;
        final an = (w['ayah_number'] as int?) ?? 0;
        final vk = '$sid:$an';
        wordsByVk.putIfAbsent(vk, () => []).add(WordWbw.fromMap(w));
      }

      for (var a in ayahs) {
        a.words = wordsByVk[a.verseKey] ?? [];
      }

      return ayahs;
    } catch (e, stack) {
      debugPrint('Error in getAyahsForPage($pageNumber): $e\n$stack');
      return [];
    }
  }

  Future<List<Ayah>> getAyahsForSurah(int surahId) async {
    final db = await database;
    final ayahMaps = await db.query(
      'ayahs',
      where: 'surah_id = ?',
      whereArgs: [surahId],
      orderBy: 'ayah_number ASC',
    );

    List<Ayah> ayahs = ayahMaps.map((e) => Ayah.fromMap(e)).toList();

    final transMaps = await db.query(
      'translations',
      where: 'surah_id = ?',
      whereArgs: [surahId],
    );

    for (var a in ayahs) {
      for (var t in transMaps) {
        if (t['ayah_number'] == a.ayahNumber) {
          if (t['edition'] == 'taisirul') {
            a.translationTaisirul = t['text_bn'] as String?;
          } else if (t['edition'] == 'tawzeehul') {
            a.translationTawzeehul = t['text_bn'] as String?;
          } else if (t['edition'] == 'shafi') {
            a.translationShafi = t['text_bn'] as String?;
          } else if (t['edition'] == 'zakaria') {
            a.translationZakaria = t['text_bn'] as String?;
          }
        }
      }
    }

    final wordMaps = await db.query(
      'words_wbw',
      where: 'surah_id = ?',
      whereArgs: [surahId],
      orderBy: 'position ASC',
    );

    Map<int, List<WordWbw>> wordsByAyah = {};
    for (var w in wordMaps) {
      final an = w['ayah_number'] as int;
      wordsByAyah.putIfAbsent(an, () => []).add(WordWbw.fromMap(w));
    }

    for (var a in ayahs) {
      a.words = wordsByAyah[a.ayahNumber] ?? [];
    }

    return ayahs;
  }

  // 5. Fetch Tafsir for a specific Ayah
  Future<Map<String, String>> getTafsirForAyah(int surahId, int ayahNumber) async {
    final db = await database;
    final maps = await db.query(
      'tafsirs',
      where: 'surah_id = ? AND ayah_number = ?',
      whereArgs: [surahId, ayahNumber],
    );

    Map<String, String> results = {};
    for (var m in maps) {
      results[m['tafsir_name'] as String] = m['text_bn'] as String;
    }
    return results;
  }

  // 6. Smart Multi-Lingual Search (Banglish, Banglarabi, English-Arabic, Bengali Synonyms)
  static final Map<String, List<String>> _searchSynonyms = {
    // Banglish & English to Bengali
    'salat': ['সালাত', 'নামায', 'নামাজ'],
    'salah': ['সালাত', 'নামায', 'নামাজ'],
    'namaz': ['নামায', 'নামাজ', 'সালাত'],
    'namaj': ['নামায', 'নামাজ', 'সালাত'],
    'roza': ['রোজা', 'রোযা', 'সাওম', 'সিয়াম'],
    'roja': ['রোজা', 'রোযা', 'সাওম', 'সিয়াম'],
    'sawm': ['সাওম', 'সিয়াম', 'রোজা', 'রোযা'],
    'siyam': ['সিয়াম', 'সাওম', 'রোজা', 'রোযা'],
    'ramadan': ['রমযান', 'রমজান', 'সাওম', 'সিয়াম'],
    'ramzan': ['রমযান', 'রমজান', 'সাওম', 'সিয়াম'],
    'zakat': ['যাকাত', 'জাকাত'],
    'jakat': ['যাকাত', 'জাকাত'],
    'jannat': ['জান্নাত', 'জান্নাতুল', 'উদ্যান', 'বেহেশত'],
    'jannah': ['জান্নাত', 'জান্নাতুল'],
    'behesht': ['জান্নাত', 'বেহেশত'],
    'heaven': ['জান্নাত'],
    'paradise': ['জান্নাত'],
    'jahannam': ['জাহান্নাম', 'জাহান্নামের', 'আগুন', 'দোযখ'],
    'jahanam': ['জাহান্নাম', 'জাহান্নামের'],
    'dojokh': ['জাহান্নাম', 'দোযখ'],
    'hell': ['জাহান্নাম'],
    'sabr': ['ধৈর্য', 'সবর'],
    'sobor': ['ধৈর্য', 'সবর'],
    'shirk': ['শিরক', 'শিরক্'],
    'tawhid': ['তাওহীদ', 'তৌহিদ'],
    'touhid': ['তাওহীদ', 'তৌহিদ'],
    'iman': ['ঈমান', 'বিশ্বাস'],
    'eeman': ['ঈমান', 'বিশ্বাস'],
    'momin': ['মুমিন', 'ঈমানদার'],
    'munafik': ['মুনাফিক', 'কপট'],
    'munafiq': ['মুনাফিক', 'কপট'],
    'kafir': ['কাফির', 'অবিশ্বাসী'],
    'riba': ['সুদ', 'রিবা'],
    'shud': ['সুদ', 'রিবা'],
    'sud': ['সুদ', 'রিবা'],
    'qurbani': ['কুরবানী', 'কোরবানী'],
    'korbani': ['কুরবানী', 'কোরবানী'],
    'hajj': ['হজ্জ', 'হজ'],
    'haj': ['হজ্জ', 'হজ'],
    'umrah': ['উমরাহ', 'উমরা'],
    'omra': ['উমরাহ', 'উমরা'],
    'dua': ['দুআ', 'দোয়া', 'প্রার্থনা'],
    'doya': ['দুআ', 'দোয়া', 'প্রার্থনা'],
    'zikr': ['যিকির', 'স্মরণ'],
    'dhikr': ['যিকির', 'স্মরণ'],
    'tawbah': ['তওবা', 'তাওবাহ', 'ক্ষমা'],
    'touba': ['তওবা', 'তাওবাহ', 'ক্ষমা'],
    'wudu': ['ওজু', 'উযূ', 'অযু'],
    'wudhu': ['ওজু', 'উযূ', 'অযু'],
    'oju': ['ওজু', 'উযূ', 'অযু'],
    'quran': ['কুরআন', 'কোরআন', 'কিতাব'],
    'koran': ['কুরআন', 'কোরআন', 'কিতাব'],
    'bismillah': ['বিসমিল্লাহ', 'আল্লাহর নামে'],
    'alhamdulillah': ['আলহামদুলিল্লাহ', 'সকল প্রশংসা'],
    'subhanallah': ['সুবহানাল্লাহ', 'পবিত্র'],
    'astagfirullah': ['ক্ষমা'],
    'allah': ['আল্লাহ', 'আল্লাহর'],
    'rasul': ['রাসূল', 'রাসুল', 'নবী'],
    'prophet': ['নবী', 'রাসূল'],
    'nabi': ['নবী', 'রাসূল'],
    'feresta': ['ফেরেশতা', 'মালাইকা'],
    'angel': ['ফেরেশতা', 'মালাইকা'],
    'kursi': ['কুরসী', 'কুরসির'],
    'ayatul kursi': ['কুরসী', 'কুরসির'],
    'jihad': ['জিহাদ', 'সংগ্রাম'],
    'qiyamah': ['কিয়ামত', 'কিয়ামাহ', 'হাশর'],
    'hasor': ['হাশর', 'কিয়ামত'],

    // Bengali to Synonyms (Banglarobi variants)
    'নামাজ': ['নামায', 'সালাত'],
    'নামায': ['নামাজ', 'সালাত'],
    'সালাত': ['সালাত', 'নামায', 'নামাজ'],
    'রোজা': ['রোজা', 'রোযা', 'সাওম', 'সিয়াম'],
    'রোযা': ['রোজা', 'রোযা', 'সাওম', 'সিয়াম'],
    'সাওম': ['সাওম', 'সিয়াম', 'রোজা', 'রোযা'],
    'সিয়াম': ['সিয়াম', 'সাওম', 'রোজা', 'রোযা'],
    'জাকাত': ['যাকাত', 'জাকাত'],
    'যাকাত': ['যাকাত', 'জাকাত'],
    'সুদ': ['সুদ', 'রিবা'],
    'দোয়া': ['দোয়া', 'দুআ', 'প্রার্থনা'],
    'দুআ': ['দুআ', 'দোয়া', 'প্রার্থনা'],
    'সবর': ['সবর', 'ধৈর্য'],
    'ধৈর্য': ['ধৈর্য', 'সবর'],
    'বেহেশত': ['জান্নাত', 'বেহেশত'],
    'দোযখ': ['জাহান্নাম', 'দোযখ'],
    'ওজু': ['ওজু', 'উযূ', 'অযু'],
    'অযু': ['ওজু', 'উযূ', 'অযু'],
    'তওবা': ['তওবা', 'তাওবাহ', 'ক্ষমা'],
    'কোরবানী': ['কুরবানী', 'কোরবানী'],
    'কুরবানী': ['কুরবানী', 'কোরবানী'],
  };

  static String _normalizeToAsciiDigits(String input) {
    const bn = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
    var out = input;
    for (int i = 0; i < 10; i++) {
      out = out.replaceAll(bn[i], i.toString());
    }
    return out;
  }

  static String _stripArabicDiacritics(String input) {
    return input
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED\u0610-\u061A\u08D4-\u08E1\u08E3-\u08FF\u0640]'), '')
        .replaceAll(RegExp(r'[إأآٱ]'), 'ا')
        .replaceAll(RegExp(r'[يى]'), 'ي')
        .replaceAll('ة', 'ه')
        .trim();
  }

  static const List<String> _activeEditions = ['tawzeehul', 'shafi', 'taisirul'];

  Future<List<Map<String, dynamic>>> searchBengali(
    String query, {
    String editionFilter = 'all',
  }) async {
    final db = await database;
    final clean = query.trim();
    if (clean.isEmpty) return [];

    // 1. Direct surah:ayah reference lookup (supports Bengali & ASCII digits)
    final asciiQuery = _normalizeToAsciiDigits(clean);
    final refMatch = RegExp(r'^(\d{1,3})\s*[:\-/\.]\s*(\d{1,3})$').firstMatch(asciiQuery);
    if (refMatch != null) {
      final sid = int.tryParse(refMatch.group(1)!);
      final aid = int.tryParse(refMatch.group(2)!);
      if (sid != null && aid != null && sid >= 1 && sid <= 114 && aid >= 1) {
        final ayahRows = await db.rawQuery('''
          SELECT a.surah_id, a.ayah_number, a.page_number, a.text_indopak,
                 s.name_bn, s.name_en
          FROM ayahs a
          JOIN surahs s ON s.id = a.surah_id
          WHERE a.surah_id = ? AND a.ayah_number = ?
          LIMIT 1;
        ''', [sid, aid]);
        if (ayahRows.isEmpty) return [];
        return _attachAllTranslations(db, ayahRows, _activeEditions, const []);
      }
    }

    // 2. Arabic script search (diacritic-insensitive)
    if (RegExp(r'[\u0600-\u06FF]').hasMatch(clean)) {
      final normQ = _stripArabicDiacritics(clean);
      if (normQ.isEmpty) return [];
      final allAyahRows = await db.rawQuery('''
        SELECT a.surah_id, a.ayah_number, a.page_number, a.text_indopak, a.text_uthmani,
               s.name_bn, s.name_en
        FROM ayahs a
        JOIN surahs s ON s.id = a.surah_id
        ORDER BY a.surah_id ASC, a.ayah_number ASC;
      ''');
      final matchedRows = <Map<String, dynamic>>[];
      for (final row in allAyahRows) {
        final indo = (row['text_indopak'] as String?) ?? '';
        final uth = (row['text_uthmani'] as String?) ?? '';
        if (indo.contains(clean) ||
            _stripArabicDiacritics(uth).contains(normQ) ||
            _stripArabicDiacritics(indo).contains(normQ)) {
          matchedRows.add(row);
          if (matchedRows.length >= 100) break;
        }
      }
      return _attachAllTranslations(db, matchedRows, _activeEditions, [clean]);
    }

    // 3. Multi-word + synonym expansion across active Bengali translations
    final lower = clean.toLowerCase();
    final List<String> tokenClauses = [];
    final List<dynamic> params = [];
    final Set<String> allExpandedTerms = {};

    if (_searchSynonyms.containsKey(lower) || _searchSynonyms.containsKey(clean)) {
      final syns = _searchSynonyms[lower] ?? _searchSynonyms[clean]!;
      final terms = <String>{clean, ...syns}.toList();
      allExpandedTerms.addAll(terms);
      tokenClauses.add('(${terms.map((_) => 't.text_bn LIKE ?').join(' OR ')})');
      for (final t in terms) {
        params.add('%$t%');
      }
    } else {
      final tokens = clean
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .take(5)
          .toList();
      for (final token in tokens) {
        final tLower = token.toLowerCase();
        final syns = _searchSynonyms[tLower] ?? _searchSynonyms[token] ?? const <String>[];
        final terms = <String>{token, ...syns}.toList();
        allExpandedTerms.addAll(terms);
        tokenClauses.add('(${terms.map((_) => 't.text_bn LIKE ?').join(' OR ')})');
        for (final t in terms) {
          params.add('%$t%');
        }
      }
    }

    if (tokenClauses.isEmpty) return [];

    final String editionClause;
    if (editionFilter != 'all' && _activeEditions.contains(editionFilter)) {
      editionClause = 't.edition = ?';
      params.add(editionFilter);
    } else {
      editionClause = "t.edition IN ('tawzeehul', 'shafi', 'taisirul')";
    }

    final whereSql = '${tokenClauses.join(' AND ')} AND $editionClause';

    // Deduplicate by unique ayah and capture which editions matched
    final ayahRows = await db.rawQuery('''
      SELECT a.surah_id, a.ayah_number, a.page_number, a.text_indopak,
             s.name_bn, s.name_en,
             GROUP_CONCAT(DISTINCT t.edition) AS matched_editions
      FROM translations t
      JOIN ayahs a ON a.surah_id = t.surah_id AND a.ayah_number = t.ayah_number
      JOIN surahs s ON s.id = t.surah_id
      WHERE $whereSql
      GROUP BY a.surah_id, a.ayah_number
      ORDER BY a.surah_id ASC, a.ayah_number ASC
      LIMIT 100;
    ''', params);

    if (ayahRows.isEmpty) return [];

    return _attachAllTranslations(
      db,
      ayahRows,
      editionFilter != 'all' ? [editionFilter] : _activeEditions,
      allExpandedTerms.toList(),
    );
  }

  Future<List<Map<String, dynamic>>> _attachAllTranslations(
    Database db,
    List<Map<String, dynamic>> ayahRows,
    List<String> preferredOrder,
    List<String> matchedTerms,
  ) async {
    if (ayahRows.isEmpty) return [];

    final conditions = List.filled(ayahRows.length, '(surah_id = ? AND ayah_number = ?)').join(' OR ');
    final params = <dynamic>[];
    for (final row in ayahRows) {
      params.add(row['surah_id']);
      params.add(row['ayah_number']);
    }

    final transRows = await db.rawQuery('''
      SELECT surah_id, ayah_number, edition, text_bn
      FROM translations
      WHERE edition IN ('tawzeehul', 'shafi', 'taisirul')
        AND ($conditions)
    ''', params);

    final Map<String, Map<String, String>> transByKey = {};
    for (final tr in transRows) {
      final key = '${tr['surah_id']}:${tr['ayah_number']}';
      final ed = tr['edition'] as String;
      final txt = (tr['text_bn'] as String?) ?? '';
      transByKey.putIfAbsent(key, () => {})[ed] = txt;
    }

    final List<Map<String, dynamic>> finalResults = [];
    for (final row in ayahRows) {
      final sid = row['surah_id'] as int;
      final aid = row['ayah_number'] as int;
      final key = '$sid:$aid';
      final transMap = transByKey[key] ?? {};

      final rawMatched = (row['matched_editions'] as String?) ?? '';
      final matchedSet = rawMatched
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet();
      final orderedMatched = _activeEditions.where((e) => matchedSet.contains(e)).toList();
      if (orderedMatched.isEmpty) {
        orderedMatched.addAll(preferredOrder.where((e) => (transMap[e] ?? '').isNotEmpty));
      }

      final primaryEdition = orderedMatched.isNotEmpty
          ? orderedMatched.first
          : _activeEditions.firstWhere((e) => (transMap[e] ?? '').isNotEmpty, orElse: () => 'tawzeehul');

      finalResults.add({
        'surah_id': sid,
        'ayah_number': aid,
        'page_number': row['page_number'] as int,
        'name_bn': row['name_bn'] as String,
        'name_en': row['name_en'] as String,
        'text_indopak': (row['text_indopak'] as String?) ?? '',
        'matched_editions': orderedMatched,
        'translations': transMap,
        'matched_terms': matchedTerms,
        'edition': primaryEdition,
        'text_bn': transMap[primaryEdition] ?? '',
      });
    }

    return finalResults;
  }

  // 7. Bookmarks Management
  Future<bool> isBookmarked(int pageNumber) async {
    final db = await _userDataDatabase;
    final maps = await db.query(
      'bookmarks',
      where: 'page_number = ?',
      whereArgs: [pageNumber],
    );
    return maps.isNotEmpty;
  }

  Future<void> addBookmark(int pageNumber, String surahName, int juzNumber) async {
    final db = await _userDataDatabase;
    await db.insert(
      'bookmarks',
      {
        'page_number': pageNumber,
        'surah_name': surahName,
        'juz_number': juzNumber,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeBookmark(int pageNumber) async {
    final db = await _userDataDatabase;
    await db.delete(
      'bookmarks',
      where: 'page_number = ?',
      whereArgs: [pageNumber],
    );
  }

  Future<List<Bookmark>> getAllBookmarks() async {
    final db = await _userDataDatabase;
    final maps = await db.query('bookmarks', orderBy: 'page_number ASC');
    return maps.map((e) => Bookmark.fromMap(e)).toList();
  }

  // 8. Last Read Management
  Future<void> saveLastRead(int pageNumber, String surahName) async {
    final db = await _userDataDatabase;
    await db.insert(
      'last_read',
      {
        'id': 1,
        'page_number': pageNumber,
        'surah_name': surahName,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getLastRead() async {
    final db = await _userDataDatabase;
    final maps = await db.query('last_read', where: 'id = 1');
    if (maps.isNotEmpty) {
      return maps.first;
    }
    return null;
  }

  // 9. Ma'ariful Quran Reference Map (8 Volumes)
  Future<Map<String, dynamic>?> getMaarifulQuranRef(int pageNumber) async {
    final db = await database;
    final maps = await db.query(
      'maariful_quran_map',
      where: 'mushaf_page = ?',
      whereArgs: [pageNumber],
      limit: 1,
    );
    if (maps.isNotEmpty) {
      return maps.first;
    }
    return null;
  }
}
