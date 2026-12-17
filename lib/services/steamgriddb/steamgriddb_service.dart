import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/multi_provider_api_keys_service.dart';
import 'package:neostation/services/scraping/scraped_media_paths.dart';
import 'package:neostation/utils/atomic_file_writer.dart';

/// Client and artwork scraper for SteamGridDB v2 API (grids / boxart,
/// heroes / wallpapers, logos, icons).
class SteamGridDbService {
  SteamGridDbService._();

  static const String baseUrl = 'https://www.steamgriddb.com/api/v2';
  static final _log = LoggerService.instance;

  static String cleanRomTitle(String romName) {
    var name = path.basenameWithoutExtension(romName);
    name = name.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ');
    name = name.replaceAll('_', ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return name.isEmpty ? romName : name;
  }

  static Future<bool> isConfigured() async =>
      MultiProviderApiKeysService.hasSteamGridDbKey();

  static Future<Map<String, dynamic>?> _getJson(String endpoint) async {
    final apiKey = await MultiProviderApiKeysService.getSteamGridDbApiKey();
    if (apiKey.isEmpty) {
      _log.w('SteamGridDB API key is not configured.');
      return null;
    }

    final uri = Uri.parse('$baseUrl$endpoint');
    try {
      final response = await http
          .get(
            uri,
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode != 200) {
        _log.w('SteamGridDB HTTP ${response.statusCode} for $endpoint');
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['success'] == true) {
        return decoded;
      }
      return null;
    } catch (e) {
      _log.e('SteamGridDB request failed ($endpoint): $e');
      return null;
    }
  }

  /// Searches SteamGridDB by game title and returns matching game objects.
  static Future<List<Map<String, dynamic>>> searchGames(String title) async {
    final encoded = Uri.encodeComponent(cleanRomTitle(title));
    final json = await _getJson('/search/autocomplete/$encoded');
    final data = json?['data'] as List<dynamic>? ?? const <dynamic>[];
    return data.whereType<Map<String, dynamic>>().toList();
  }

  /// Fetches artwork items from `/grids/game/{id}`, `/heroes/game/{id}`,
  /// `/logos/game/{id}`, or `/icons/game/{id}`.
  static Future<List<Map<String, dynamic>>> fetchAssets(
    int gameId,
    String resourceType, {
    String? dimensions,
  }) async {
    final suffix = dimensions != null && dimensions.isNotEmpty
        ? '?dimensions=${Uri.encodeComponent(dimensions)}'
        : '';
    final json = await _getJson('/$resourceType/game/$gameId$suffix');
    final data = json?['data'] as List<dynamic>? ?? const <dynamic>[];
    return data.whereType<Map<String, dynamic>>().toList();
  }

  static String? _pickBestUrl(List<Map<String, dynamic>> items) {
    if (items.isEmpty) return null;
    items.sort((a, b) {
      final aScore = (int.tryParse(a['score']?.toString() ?? '0') ?? 0);
      final bScore = (int.tryParse(b['score']?.toString() ?? '0') ?? 0);
      return bScore.compareTo(aScore);
    });
    for (final item in items) {
      final url = item['url']?.toString() ?? item['thumb']?.toString();
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// Downloads grids (boxart), heroes (wallpapers), logos, and icons for a
  /// matched SteamGridDB game ID.
  static Future<int> downloadAssetsForGameId({
    required int gameId,
    required String systemFolder,
    required String romName,
    String? appSystemId,
    bool forceOverwrite = false,
  }) async {
    final enabledCategories =
        await MultiProviderApiKeysService.enabledAssetCategories();
    final mediaRoot = await ScrapedMediaPaths.getMediaDirectory();
    final baseName = await ScrapedMediaPaths.artBaseName(romName, appSystemId);

    final downloads = <({String category, String folder, String? url})>[];

    if (enabledCategories.contains('boxart')) {
      final grids = await fetchAssets(gameId, 'grids', dimensions: '600x900');
      final fallbackGrids = grids.isEmpty
          ? await fetchAssets(gameId, 'grids')
          : grids;
      downloads.add((
        category: 'boxart',
        folder: ScrapedMediaPaths.folderFor('box2D'),
        url: _pickBestUrl(fallbackGrids),
      ));
    }

    if (enabledCategories.contains('wallpapers')) {
      final heroes = await fetchAssets(gameId, 'heroes');
      downloads.add((
        category: 'wallpapers',
        folder: ScrapedMediaPaths.folderFor('fanart'),
        url: _pickBestUrl(heroes),
      ));
    }

    if (enabledCategories.contains('logos')) {
      final logos = await fetchAssets(gameId, 'logos');
      downloads.add((
        category: 'logos',
        folder: ScrapedMediaPaths.folderFor('wheel'),
        url: _pickBestUrl(logos),
      ));
    }

    if (enabledCategories.contains('icons')) {
      final icons = await fetchAssets(gameId, 'icons');
      downloads.add((
        category: 'icons',
        folder: 'icons',
        url: _pickBestUrl(icons),
      ));
    }

    int count = 0;
    for (final d in downloads) {
      final url = d.url;
      if (url == null || url.isEmpty) continue;
      final extMatch = RegExp(r'\.([A-Za-z0-9]{2,5})(?:\?|\$)').firstMatch(url);
      final ext = extMatch?.group(1)?.toLowerCase() ?? 'png';
      final destFile = File(
        path.join(mediaRoot, systemFolder, d.folder, '$baseName.$ext'),
      );
      if (await destFile.exists() && !forceOverwrite) {
        count++;
        continue;
      }
      try {
        final resp = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 45));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          await writeFileAtomically(destFile, resp.bodyBytes);
          count++;
        }
      } catch (e) {
        _log.w('SteamGridDB asset download failed (${d.category}): $e');
      }
    }
    return count;
  }
}
