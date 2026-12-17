import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/multi_provider_api_keys_service.dart';
import 'package:neostation/services/scraping/scraped_media_paths.dart';
import 'package:neostation/utils/atomic_file_writer.dart';

/// Client and metadata/artwork scraper for TheGamesDB v1 API.
class TheGamesDbService {
  TheGamesDbService._();

  static const String baseUrl = 'https://api.thegamesdb.net/v1';
  static final _log = LoggerService.instance;

  static Map<int, String>? _platformIdToName;

  /// Clean a ROM filename into a human-readable search query.
  static String cleanRomTitle(String romName) {
    var name = path.basenameWithoutExtension(romName);
    name = name.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ');
    name = name.replaceAll('_', ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return name.isEmpty ? romName : name;
  }

  static Future<bool> isConfigured() async =>
      MultiProviderApiKeysService.hasTheGamesDbKey();

  static Future<Map<String, dynamic>?> _getJson(
    String endpoint,
    Map<String, String> queryParams,
  ) async {
    final apiKey = await MultiProviderApiKeysService.getTheGamesDbApiKey();
    if (apiKey.isEmpty) {
      _log.w('TheGamesDB API key is not configured.');
      return null;
    }

    final params = <String, String>{'apikey': apiKey, ...queryParams};
    final uri = Uri.parse('$baseUrl$endpoint').replace(queryParameters: params);

    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 25));
      if (response.statusCode != 200) {
        _log.w('TheGamesDB HTTP ${response.statusCode} for $endpoint');
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } catch (e) {
      _log.e('TheGamesDB request failed ($endpoint): $e');
      return null;
    }
  }

  static Future<void> _ensurePlatformsLoaded() async {
    if (_platformIdToName != null) return;
    final json = await _getJson('/Platforms', {});
    final platformsMap =
        json?['data']?['platforms'] as Map<String, dynamic>? ?? {};
    final map = <int, String>{};
    for (final entry in platformsMap.entries) {
      if (entry.value is Map<String, dynamic>) {
        final p = entry.value as Map<String, dynamic>;
        final id = int.tryParse(p['id']?.toString() ?? entry.key);
        final pname = p['name']?.toString();
        if (id != null && pname != null && pname.isNotEmpty) {
          map[id] = pname;
        }
      }
    }
    _platformIdToName = map;
  }

  /// Searches games on TheGamesDB by name, optionally filtering by platform name.
  static Future<List<Map<String, dynamic>>> searchGames(
    String title, {
    String? systemHint,
  }) async {
    final cleanTitle = cleanRomTitle(title);
    final json = await _getJson('/Games/ByGameName', {
      'name': cleanTitle,
      'fields': 'players,publishers,genres,overview,rating,platform,developers',
      'include': 'boxart',
    });
    if (json == null) return const [];

    await _ensurePlatformsLoaded();

    final gamesList =
        json['data']?['games'] as List<dynamic>? ?? const <dynamic>[];
    final baseImgUrl =
        (json['data']?['base_img_url'] as Map<String, dynamic>?)?['original']
            ?.toString() ??
        'https://cdn.thegamesdb.net/images/original/';
    final boxartByGameId =
        json['include']?['boxart']?['data'] as Map<String, dynamic>? ?? {};

    final results = <Map<String, dynamic>>[];
    for (final raw in gamesList) {
      if (raw is! Map<String, dynamic>) continue;
      final game = Map<String, dynamic>.from(raw);
      final gameId = int.tryParse(game['id']?.toString() ?? '');
      final platformId = int.tryParse(game['platform']?.toString() ?? '');
      final platformName = platformId != null
          ? (_platformIdToName?[platformId] ?? '')
          : '';

      final artEntries = <Map<String, String>>[];
      if (gameId != null) {
        final gameBoxarts = boxartByGameId[gameId.toString()];
        if (gameBoxarts is List) {
          for (final item in gameBoxarts) {
            if (item is Map<String, dynamic>) {
              final fn = item['filename']?.toString() ?? '';
              final side = item['side']?.toString() ?? 'front';
              if (fn.isNotEmpty) {
                artEntries.add({
                  'side': side,
                  'url': fn.startsWith('http') ? fn : '$baseImgUrl$fn',
                });
              }
            }
          }
        }
      }

      game['_platform_name'] = platformName;
      game['_art_entries'] = artEntries;
      results.add(game);
    }

    if (systemHint != null &&
        systemHint.trim().isNotEmpty &&
        results.length > 1) {
      final hintLower = systemHint.toLowerCase();
      results.sort((a, b) {
        final aPlat = (a['_platform_name']?.toString() ?? '').toLowerCase();
        final bPlat = (b['_platform_name']?.toString() ?? '').toLowerCase();
        final aMatch = aPlat.contains(hintLower) || hintLower.contains(aPlat)
            ? 1
            : 0;
        final bMatch = bPlat.contains(hintLower) || hintLower.contains(bPlat)
            ? 1
            : 0;
        return bMatch.compareTo(aMatch);
      });
    }

    return results;
  }

  /// Fetches additional images (fanart, screenshots, clearlogo, boxart) for a
  /// specific TheGamesDB game ID.
  static Future<Map<String, List<String>>> fetchGameImages(int gameId) async {
    final grouped = <String, List<String>>{
      'boxart': [],
      'fanart': [],
      'screenshot': [],
      'clearlogo': [],
    };
    final json = await _getJson('/Games/Images', {
      'games_id': gameId.toString(),
    });
    if (json == null) return grouped;

    final baseImgUrl =
        (json['data']?['base_img_url'] as Map<String, dynamic>?)?['original']
            ?.toString() ??
        'https://cdn.thegamesdb.net/images/original/';
    final imagesByGame =
        json['data']?['images']?[gameId.toString()] as List<dynamic>? ??
        const <dynamic>[];

    for (final raw in imagesByGame) {
      if (raw is! Map<String, dynamic>) continue;
      final type = raw['type']?.toString().toLowerCase() ?? '';
      final fn = raw['filename']?.toString() ?? '';
      if (fn.isEmpty) continue;
      final url = fn.startsWith('http') ? fn : '$baseImgUrl$fn';
      if (grouped.containsKey(type)) {
        grouped[type]!.add(url);
      }
    }
    return grouped;
  }

  /// Maps a TheGamesDB game record to NeoStation's metadata column map.
  static Map<String, dynamic> mapGameToMetadata(
    Map<String, dynamic> game,
    String filename, {
    String preferredLanguage = 'en',
  }) {
    final overview = game['overview']?.toString().trim();
    final meta = <String, dynamic>{
      'filename': filename,
      'real_name': game['game_title']?.toString().trim().isNotEmpty == true
          ? game['game_title'].toString().trim()
          : cleanRomTitle(filename),
      'release_date': game['release_date']?.toString(),
      'developer':
          game['developers'] is List && (game['developers'] as List).isNotEmpty
          ? (game['developers'] as List).first.toString()
          : null,
      'publisher':
          game['publishers'] is List && (game['publishers'] as List).isNotEmpty
          ? (game['publishers'] as List).first.toString()
          : null,
      'genre': game['genres'] is List && (game['genres'] as List).isNotEmpty
          ? (game['genres'] as List).first.toString()
          : null,
      'players': game['players']?.toString(),
    };

    final ratingVal = double.tryParse(game['rating']?.toString() ?? '');
    if (ratingVal != null) {
      meta['rating'] = ratingVal;
    }

    if (overview != null && overview.isNotEmpty) {
      meta['description_en'] = overview;
      switch (preferredLanguage) {
        case 'es':
          meta['description_es'] = overview;
          break;
        case 'fr':
          meta['description_fr'] = overview;
          break;
        case 'de':
          meta['description_de'] = overview;
          break;
        case 'it':
          meta['description_it'] = overview;
          break;
        case 'pt':
          meta['description_pt'] = overview;
          break;
        default:
          break;
      }
    }
    return meta;
  }

  /// Downloads available assets (boxart, fanart/wallpapers, screenshots, logos)
  /// from TheGamesDB for a matched game.
  static Future<int> downloadAssetsForGame({
    required Map<String, dynamic> game,
    required String systemFolder,
    required String romName,
    String? appSystemId,
    bool forceOverwrite = false,
  }) async {
    final gameId = int.tryParse(game['id']?.toString() ?? '');
    if (gameId == null) return 0;

    final enabledCategories =
        await MultiProviderApiKeysService.enabledAssetCategories();
    final mediaRoot = await ScrapedMediaPaths.getMediaDirectory();
    final baseName = await ScrapedMediaPaths.artBaseName(romName, appSystemId);

    final images = await fetchGameImages(gameId);

    // Also include boxart entries returned in search include
    final searchArts =
        game['_art_entries'] as List<Map<String, String>>? ?? const [];
    for (final entry in searchArts) {
      final url = entry['url'];
      if (url != null && url.isNotEmpty && !images['boxart']!.contains(url)) {
        images['boxart']!.insert(0, url);
      }
    }

    final targets = <({String category, String folder, String? url})>[];
    if (enabledCategories.contains('boxart') && images['boxart']!.isNotEmpty) {
      targets.add((
        category: 'boxart',
        folder: ScrapedMediaPaths.folderFor('box2D'),
        url: images['boxart']!.first,
      ));
    }
    if (enabledCategories.contains('wallpapers') &&
        images['fanart']!.isNotEmpty) {
      targets.add((
        category: 'wallpapers',
        folder: ScrapedMediaPaths.folderFor('fanart'),
        url: images['fanart']!.first,
      ));
    }
    if (enabledCategories.contains('screenshots') &&
        images['screenshot']!.isNotEmpty) {
      targets.add((
        category: 'screenshots',
        folder: ScrapedMediaPaths.folderFor('ss'),
        url: images['screenshot']!.first,
      ));
    }
    if (enabledCategories.contains('logos') &&
        images['clearlogo']!.isNotEmpty) {
      targets.add((
        category: 'logos',
        folder: ScrapedMediaPaths.folderFor('wheel'),
        url: images['clearlogo']!.first,
      ));
    }

    int downloaded = 0;
    for (final t in targets) {
      final url = t.url;
      if (url == null || url.isEmpty) continue;
      final extMatch = RegExp(r'\.([A-Za-z0-9]{2,5})(?:\?|\$)').firstMatch(url);
      final ext = extMatch?.group(1)?.toLowerCase() ?? 'png';
      final destPath = path.join(
        mediaRoot,
        systemFolder,
        t.folder,
        '$baseName.$ext',
      );
      final destFile = File(destPath);
      if (await destFile.exists() && !forceOverwrite) {
        downloaded++;
        continue;
      }
      try {
        final resp = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 45));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          await writeFileAtomically(destFile, resp.bodyBytes);
          downloaded++;
        }
      } catch (e) {
        _log.w('TheGamesDB asset download failed (${t.category}): $e');
      }
    }
    return downloaded;
  }
}
