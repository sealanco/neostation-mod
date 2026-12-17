import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:neostation/services/config_service.dart';
import 'package:neostation/services/logger_service.dart';

/// Persists API keys and multi-provider orchestration toggles for
/// TheGamesDB, SteamGridDB, and ScreenScraper in the user-data directory.
class MultiProviderApiKeysService {
  MultiProviderApiKeysService._();

  static final _log = LoggerService.instance;
  static const String _configFileName = 'multi_provider_scraper_config.json';

  static Map<String, dynamic>? _cache;

  static Future<File> _configFile() async {
    final mediaDir = await ConfigService.getMediaPath();
    final parentDir = Directory(path.dirname(mediaDir));
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }
    return File(path.join(parentDir.path, _configFileName));
  }

  static Map<String, dynamic> _defaults() => {
    'thegamesdb_api_key': '',
    'steamgriddb_api_key': '',
    'enable_screenscraper': true,
    'enable_thegamesdb': true,
    'enable_steamgriddb': true,
    'download_boxart': true,
    'download_wallpapers': true,
    'download_logos': true,
    'download_screenshots': true,
    'download_videos': true,
    'download_details': true,
    'download_icons': true,
  };

  static Future<Map<String, dynamic>> loadConfig({
    bool forceReload = false,
  }) async {
    if (!forceReload && _cache != null) {
      return Map<String, dynamic>.from(_cache!);
    }
    final merged = _defaults();
    try {
      final file = await _configFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            merged.addAll(decoded);
          }
        }
      }
    } catch (e) {
      _log.e('Failed to load multi-provider scraper config: $e');
    }
    _cache = merged;
    return Map<String, dynamic>.from(merged);
  }

  static Future<bool> saveConfig(Map<String, dynamic> updates) async {
    try {
      final current = await loadConfig();
      current.addAll(updates);
      final file = await _configFile();
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(current),
        flush: true,
      );
      if (await file.exists()) {
        await file.delete();
      }
      await tmpFile.rename(file.path);
      _cache = Map<String, dynamic>.from(current);
      return true;
    } catch (e) {
      _log.e('Failed to save multi-provider scraper config: $e');
      return false;
    }
  }

  static Future<String> getTheGamesDbApiKey() async {
    final cfg = await loadConfig();
    return (cfg['thegamesdb_api_key']?.toString() ?? '').trim();
  }

  static Future<bool> setTheGamesDbApiKey(String apiKey) async =>
      saveConfig({'thegamesdb_api_key': apiKey.trim()});

  static Future<String> getSteamGridDbApiKey() async {
    final cfg = await loadConfig();
    return (cfg['steamgriddb_api_key']?.toString() ?? '').trim();
  }

  static Future<bool> setSteamGridDbApiKey(String apiKey) async =>
      saveConfig({'steamgriddb_api_key': apiKey.trim()});

  static Future<bool> hasTheGamesDbKey() async =>
      (await getTheGamesDbApiKey()).isNotEmpty;

  static Future<bool> hasSteamGridDbKey() async =>
      (await getSteamGridDbApiKey()).isNotEmpty;

  static Future<bool> isProviderEnabled(String providerKey) async {
    final cfg = await loadConfig();
    return cfg[providerKey] as bool? ?? true;
  }

  static Future<List<String>> enabledAssetCategories() async {
    final cfg = await loadConfig();
    final categories = <String>[];
    if (cfg['download_boxart'] as bool? ?? true) {
      categories.add('boxart');
    }
    if (cfg['download_wallpapers'] as bool? ?? true) {
      categories.add('wallpapers');
    }
    if (cfg['download_logos'] as bool? ?? true) {
      categories.add('logos');
    }
    if (cfg['download_screenshots'] as bool? ?? true) {
      categories.add('screenshots');
    }
    if (cfg['download_videos'] as bool? ?? true) {
      categories.add('videos');
    }
    if (cfg['download_icons'] as bool? ?? true) {
      categories.add('icons');
    }
    return categories;
  }
}
