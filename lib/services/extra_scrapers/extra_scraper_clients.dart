import 'dart:convert';

import 'package:http/http.dart' as http;

/// The key was refused or the allowance is used up: stop asking this source.
class ExtraSourceRefused implements Exception {
  final String source;
  final int status;
  ExtraSourceRefused(this.source, this.status);
  @override
  String toString() => '$source refused the request (HTTP $status)';
}

/// Lower-case title without tags, articles or punctuation, for matching.
String normalizeTitle(String title) => title
    .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
    .toLowerCase()
    .replaceAll(RegExp(r'\b(the|a|an)\b'), ' ')
    .replaceAll('&', 'and')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

Future<Map<String, dynamic>?> _getJson(
  String source,
  Uri uri, [
  Map<String, String>? headers,
]) async {
  final res = await http
      .get(uri, headers: headers)
      .timeout(const Duration(seconds: 30));
  if (const [401, 403, 429].contains(res.statusCode)) {
    throw ExtraSourceRefused(source, res.statusCode);
  }
  if (res.statusCode != 200) return null;
  return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
}

class TheGamesDbClient {
  final String apiKey;
  Map<String, String>? _genres;
  TheGamesDbClient(this.apiKey);

  /// NeoStation system id to TheGamesDB platform id. Unlisted systems are
  /// skipped rather than searched across every platform.
  static const Map<String, int> platforms = {
    'nes': 7,
    'fc': 7,
    'snes': 6,
    'sfc': 6,
    'n64': 3,
    'gc': 2,
    'wii': 9,
    'wiiu': 38,
    'switch': 4971,
    'gb': 4,
    'gbc': 41,
    'gba': 5,
    'ds': 8,
    '3ds': 4912,
    'ps1': 10,
    'ps2': 11,
    'ps3': 12,
    'psp': 13,
    'vita': 39,
    'xbox': 14,
    'xbox360': 15,
    'genesis': 18,
    'md': 36,
    'sms': 35,
    'gg': 20,
    'sat': 17,
    'dc': 16,
    'scd': 21,
    'mcd': 21,
    '32x': 33,
    'arc': 23,
    'mame': 23,
    'fbneo': 23,
    'neogeo': 24,
    'tg16': 34,
    'pce': 34,
    '2600': 22,
    '5200': 26,
    '7800': 27,
    'lynx': 4924,
    'jag': 28,
    '3do': 25,
    'c64': 40,
    'msx': 4929,
    'ngp': 4922,
    'ngpc': 4923,
    'ws': 4925,
    'wsc': 4926,
  };

  Future<Map<String, dynamic>?> _get(String path, Map<String, String> query) =>
      _getJson(
        'TheGamesDB',
        Uri.https('api.thegamesdb.net', path, {'apikey': apiKey, ...query}),
      );

  Future<bool> test() async => await _get('/v1/Platforms', {}) != null;

  /// The game whose title matches exactly (after [normalizeTitle]).
  Future<Map<String, dynamic>?> find(String title, int platform) async {
    final json = await _get('/v1/Games/ByGameName', {
      'name': title,
      'fields': 'overview,genres',
      'filter[platform]': '$platform',
    });
    final wanted = normalizeTitle(title);
    for (final game in (json?['data']?['games'] as List?) ?? const []) {
      if (normalizeTitle('${game['game_title']}') == wanted) {
        return Map<String, dynamic>.from(game as Map);
      }
    }
    return null;
  }

  Future<String?> genreNames(List<dynamic>? ids) async {
    if (ids == null || ids.isEmpty) return null;
    if (_genres == null) {
      final json = await _get('/v1/Genres', {});
      final data = (json?['data']?['genres'] as Map?) ?? const {};
      _genres = {
        for (final e in data.entries) '${e.key}': '${e.value['name']}',
      };
    }
    final names = ids.map((id) => _genres!['$id']).whereType<String>();
    return names.isEmpty ? null : names.join(', ');
  }

  /// Image URLs by NeoStation media type.
  Future<Map<String, String>> images(Object gameId) async {
    final json = await _get('/v1/Games/Images', {
      'games_id': '$gameId',
      'filter[type]': 'boxart,fanart,screenshot,clearlogo',
    });
    final base = json?['data']?['base_url']?['original'];
    final list = json?['data']?['images']?['$gameId'] as List?;
    final found = <String, String>{};
    if (base == null || list == null) return found;
    const types = {
      'boxart': 'box2D',
      'fanart': 'fanart',
      'screenshot': 'ss',
      'clearlogo': 'wheel',
    };
    for (final image in list) {
      final type = types[image['type']];
      if (type == null || image['side'] == 'back') continue;
      found.putIfAbsent(type, () => '$base${image['filename']}');
    }
    return found;
  }
}

class SteamGridDbClient {
  final String apiKey;
  SteamGridDbClient(this.apiKey);

  Future<List<dynamic>> _list(
    List<String> segments, [
    Map<String, String>? query,
  ]) async {
    final uri = Uri(
      scheme: 'https',
      host: 'www.steamgriddb.com',
      pathSegments: ['api', 'v2', ...segments],
      queryParameters: query,
    );
    final json = await _getJson('SteamGridDB', uri, {
      'Authorization': 'Bearer $apiKey',
    });
    return (json?['data'] as List?) ?? const [];
  }

  /// Throws [ExtraSourceRefused] for a bad key.
  Future<bool> test() async =>
      (await _list(['search', 'autocomplete', 'mario'])).isNotEmpty;

  /// Fetches only the [wanted] media types (box2D, fanart, wheel).
  Future<Map<String, String>> images(String title, Set<String> wanted) async {
    final name = normalizeTitle(title);
    final results = await _list(['search', 'autocomplete', title]);
    final match = results.where((g) => normalizeTitle('${g['name']}') == name);
    final found = <String, String>{};
    if (match.isEmpty) return found;
    final id = '${match.first['id']}';
    const endpoints = {'box2D': 'grids', 'fanart': 'heroes', 'wheel': 'logos'};
    for (final e in endpoints.entries) {
      if (!wanted.contains(e.key)) continue;
      final list = await _list([
        e.value,
        'game',
        id,
      ], e.key == 'box2D' ? {'dimensions': '600x900'} : null);
      if (list.isNotEmpty) found[e.key] = '${list.first['url']}';
    }
    return found;
  }
}
