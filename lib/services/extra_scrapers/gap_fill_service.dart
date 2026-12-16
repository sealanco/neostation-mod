import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import '../../constants/system_folder_names.dart';
import '../../data/datasources/sqlite_service.dart';
import '../../repositories/extra_scraper_keys_repository.dart';
import '../../repositories/game_library_repository.dart';
import '../../utils/atomic_file_writer.dart';
import '../logger_service.dart';
import '../scraping/scraped_media_paths.dart';
import 'extra_scraper_clients.dart';

/// Fills what ScreenScraper left missing, for every scanned ROM: details from
/// TheGamesDB, art from TheGamesDB and then SteamGridDB. Never overwrites.
/// Videos stay with ScreenScraper.
class GapFillService {
  GapFillService._();

  static final _log = LoggerService.instance;
  static const _types = ['box2D', 'ss', 'fanart', 'wheel'];
  static const _extensions = ['png', 'jpg', 'jpeg', 'webp'];

  static bool cancelled = false;
  static bool running = false;

  static Future<String> run(void Function(String) onProgress) async {
    if (running) return 'Already running.';
    final tgdbKey = await ExtraScraperKeysRepository.read(
      ExtraScraperKeysRepository.theGamesDb,
    );
    final sgdbKey = await ExtraScraperKeysRepository.read(
      ExtraScraperKeysRepository.steamGridDb,
    );
    var tgdb = tgdbKey.isEmpty ? null : TheGamesDbClient(tgdbKey);
    var sgdb = sgdbKey.isEmpty ? null : SteamGridDbClient(sgdbKey);
    if (tgdb == null && sgdb == null) return 'Add at least one API key.';

    running = true;
    cancelled = false;
    var updated = 0;
    final refused = <String>[];
    try {
      final mediaDir = await ScrapedMediaPaths.getMediaDirectory();
      final db = await SqliteService.getDatabase();
      for (final system in await GameLibraryRepository.getDetectedSystems()) {
        final id = '${system['id']}';
        final rowId = SystemFolderNames.rowSystemFolder(id);
        final folder = SystemFolderNames.rowSystemFolder(
          '${system['folder_name']}',
        );
        final platform = TheGamesDbClient.platforms[id];
        final roms = await GameLibraryRepository.getRomsForScraping(
          id,
          'all',
          mediaWanted: true,
        );
        for (final rom in roms) {
          if (cancelled || (tgdb == null && sgdb == null)) break;
          final filename = '${rom['filename']}';
          onProgress('${system['name']}: $filename');
          try {
            final base = await ScrapedMediaPaths.artBaseName(filename, rowId);
            File target(String type, String ext) => File(
              path.join(
                mediaDir,
                folder,
                ScrapedMediaPaths.folderFor(type),
                '$base.$ext',
              ),
            );
            final missing = <String>{
              for (final type in _types)
                if (!_extensions.any((e) => target(type, e).existsSync())) type,
            };
            final rows = await db.query(
              'user_screenscraper_metadata',
              where: 'app_system_id = ? AND filename = ?',
              whereArgs: [rowId, filename],
              limit: 1,
            );
            final row = rows.isEmpty ? null : rows.first;
            final needsText = '${row?['description_en'] ?? ''}'.isEmpty;
            if (missing.isEmpty && !needsText) continue;

            final known = '${row?['real_name'] ?? ''}';
            final title = (known.isNotEmpty ? known : base)
                .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), '')
                .trim();
            var changed = false;
            final urls = <String, String>{};

            if (tgdb != null && platform != null) {
              try {
                final game = await tgdb.find(title, platform);
                if (game != null) {
                  final overview = '${game['overview'] ?? ''}';
                  if (needsText && overview.isNotEmpty) {
                    final date = DateTime.tryParse(
                      '${game['release_date']}',
                    );
                    changed = await GameLibraryRepository.fillGameMetadataGaps({
                      'filename': filename,
                      'real_name': '${game['game_title']}',
                      'description_en': overview,
                      'genre': await tgdb.genreNames(game['genres'] as List?),
                      'release_date': date?.toIso8601String(),
                    }, rowId);
                  }
                  if (missing.isNotEmpty) {
                    urls.addAll(await tgdb.images(game['id'] as Object));
                  }
                }
              } on ExtraSourceRefused catch (e) {
                refused.add('$e');
                tgdb = null;
              }
            }

            final still = missing.difference(urls.keys.toSet());
            if (sgdb != null && still.any((t) => t != 'ss')) {
              try {
                urls.addAll(await sgdb.images(title, still));
              } on ExtraSourceRefused catch (e) {
                refused.add('$e');
                sgdb = null;
              }
            }

            for (final type in missing) {
              final url = urls[type];
              if (url == null) continue;
              final ext = path
                  .extension(Uri.parse(url).path)
                  .replaceFirst('.', '')
                  .toLowerCase();
              if (!_extensions.contains(ext)) continue;
              final res = await http
                  .get(Uri.parse(url))
                  .timeout(const Duration(seconds: 60));
              if (res.statusCode != 200 || res.bodyBytes.isEmpty) continue;
              await writeFileAtomically(target(type, ext), res.bodyBytes);
              changed = true;
            }
            if (changed) updated++;
          } catch (e) {
            // No URL in the log: TheGamesDB carries the key in the query.
            _log.w('Gap fill failed for $filename (${e.runtimeType})');
          }
        }
      }
    } finally {
      running = false;
    }
    return [
      cancelled ? 'Stopped.' : 'Done.',
      '$updated games updated.',
      ...refused,
    ].join(' ');
  }
}
