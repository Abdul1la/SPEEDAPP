import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart' show BuiltInMapCachingProvider;
import 'package:http/http.dart' as http;

/// Whether Google's map pictures can be shown here.
enum GoogleTilesStatus {
  /// No Google key on this device (only Android passes it to the app).
  noKey,

  /// Not asked yet.
  untried,

  /// Google opened a session: its pictures are shown.
  working,

  /// Google said no: billing or the Map Tiles API off for the key, the key
  /// limited to other uses, or the month's quota used up. The map shows
  /// OpenStreetMap meanwhile and asks again every few minutes.
  refused,
}

/// One session from Google: its map pictures in one look.
@immutable
class GoogleTileSession {
  const GoogleTileSession({
    required this.token,
    required this.expiry,
    required this.style,
  });

  final String token;
  final DateTime expiry;

  /// The look ([GoogleTiles.open]'s `style`), also the pictures' cache name.
  final String style;

  /// Sessions last about two weeks; a new one is opened an hour before.
  bool get fresh =>
      DateTime.now().isBefore(expiry.subtract(const Duration(hours: 1)));
}

/// Google's own map pictures (Google Map Tiles API, 2D roadmap), drawn by
/// the app itself, for screens where Google's map component can't run:
/// it needs Google Play services, and car screens such as BYD's have none.
///
/// Uses the app's Google Maps key (MAPS_API_KEY), which needs billing and
/// the "Map Tiles API" turned on in Google Cloud Console. Until then Google
/// refuses ([GoogleTilesStatus.refused]) and the map shows OpenStreetMap.
/// Opening a session and asking for the copyright line are free; each map
/// picture is billed (100,000 a month free in 2026). Pictures are kept in
/// flutter_map's cache as long as Google's Cache-Control allows, under a
/// name without the session (see [cacheKey]), so a new session doesn't
/// download them again.
abstract final class GoogleTiles {
  static String? _key;
  static Map<String, String> _identity = const {};

  /// Whether Google wants the app's identity with each request: only when
  /// the key is limited to this Android app. (Sent with a key that isn't,
  /// Google answers "Requested entity was not found".)
  static bool _sendIdentity = false;
  static final _sessions = <String, GoogleTileSession>{};
  static final _opening = <String, Future<GoogleTileSession?>>{};
  static final _styleOfToken = <String, String>{};
  static DateTime? _waitUntil;

  /// After Google says no, and after no answer (no internet).
  static const _afterRefusal = Duration(minutes: 3);
  static const _afterNoAnswer = Duration(seconds: 20);

  static const _host = 'tile.googleapis.com';

  /// Whether Google's pictures are shown; Settings and the map listen.
  static final status = ValueNotifier(GoogleTilesStatus.noKey);

  /// Google's last refusal, as it said it (shown in Settings).
  static String? refusal;

  @visibleForTesting
  static http.Client client = http.Client();

  /// Called at start with the key from Android, and the app's package and
  /// signing fingerprint, which Google checks when the key is limited to
  /// this Android app (sent only then: see [_sendIdentity]).
  static void configure({required String key, String? package, String? cert}) {
    _key = key;
    _identity = {
      if (package != null && package.isNotEmpty) 'X-Android-Package': package,
      if (cert != null && cert.isNotEmpty) 'X-Android-Cert': cert,
    };
    if (status.value == GoogleTilesStatus.noKey) {
      status.value = GoogleTilesStatus.untried;
    }
  }

  @visibleForTesting
  static void reset() {
    _key = null;
    _identity = const {};
    _sendIdentity = false;
    _sessions.clear();
    _opening.clear();
    _styleOfToken.clear();
    _waitUntil = null;
    refusal = null;
    status.value = GoogleTilesStatus.noKey;
  }

  /// Whether there is a key to ask Google with.
  static bool get hasKey => _key != null;

  /// Headers for every request to Google (map pictures too).
  static Map<String, String> get headers =>
      _sendIdentity ? _identity : const {};

  /// The open session for [style], if still fresh.
  static GoogleTileSession? sessionFor(String style) {
    final session = _sessions[style];
    return session != null && session.fresh ? session : null;
  }

  /// Opens a session for [style] ([styles]: its JSON style list, or null
  /// for Google's own look), or gives the open one. Null when there is no
  /// key, Google said no, or no answer; asks again only after a pause.
  static Future<GoogleTileSession?> open(
    String style, {
    String? styles,
    bool highDpi = false,
  }) {
    final open = sessionFor(style);
    if (open != null) return SynchronousFuture(open);
    final wait = _waitUntil;
    if (_key == null || (wait != null && DateTime.now().isBefore(wait))) {
      return SynchronousFuture(null);
    }
    // (A block, not `=> _opening.remove(style)`: that gives back this
    // very future, and whenComplete would wait for it forever.)
    return _opening[style] ??= _create(style, styles, highDpi).whenComplete(() {
      _opening.remove(style);
    });
  }

  static Future<GoogleTileSession?> _create(
    String style,
    String? styles,
    bool highDpi,
  ) async {
    final locale = PlatformDispatcher.instance.locale;
    final body = {
      'mapType': 'roadmap',
      'language': locale.toLanguageTag(),
      'region': (locale.countryCode ?? 'IQ').toUpperCase(),
      // High-density pictures: twice the pixels for the same area, with
      // labels drawn at twice the size, so they look normal on the screen.
      if (highDpi) 'scale': 'scaleFactor2x',
      if (highDpi) 'highDpi': true,
      if (styles != null) 'styles': jsonDecode(styles),
    };
    Future<http.Response> ask(bool identity) => client
        .post(
          Uri.https(_host, '/v1/createSession', {'key': _key}),
          headers: {
            if (identity) ..._identity,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));
    http.Response response;
    try {
      response = await ask(_sendIdentity);
      // A key limited to this Android app wants the app's identity: ask
      // again with it, and keep sending it if that works.
      if (response.statusCode != 200 &&
          !_sendIdentity &&
          _identity.isNotEmpty) {
        final withIdentity = await ask(true);
        if (withIdentity.statusCode == 200 ||
            response.body.contains('Android')) {
          response = withIdentity;
          _sendIdentity = withIdentity.statusCode == 200;
        }
      }
    } on Exception {
      _waitUntil = DateTime.now().add(_afterNoAnswer);
      return null;
    }
    if (response.statusCode != 200) {
      _refuse(_reason(response));
      return null;
    }
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final token = json['session'] as String;
      final seconds = int.parse('${json['expiry']}');
      final session = GoogleTileSession(
        token: token,
        expiry: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
        style: style,
      );
      _sessions[style] = session;
      _styleOfToken[token] = style;
      _waitUntil = null;
      refusal = null;
      status.value = GoogleTilesStatus.working;
      return session;
    } on Object {
      _refuse('Google sent an answer the app can\'t read.');
      return null;
    }
  }

  static String _reason(http.Response response) {
    try {
      final error = (jsonDecode(response.body) as Map)['error'] as Map;
      return 'Google: ${error['message']} (${response.statusCode})';
    } on Object {
      return 'Google said no (${response.statusCode}).';
    }
  }

  static void _refuse(String reason) {
    refusal = reason;
    _sessions.clear();
    _waitUntil = DateTime.now().add(_afterRefusal);
    status.value = GoogleTilesStatus.refused;
  }

  /// A map picture failed with [statusCode]: Google stopped serving them
  /// (billing turned off, quota used up), so show OpenStreetMap for now.
  static void pictureFailed(int statusCode) {
    if (statusCode == 401 || statusCode == 403 || statusCode == 429) {
      _refuse('Google stopped sending map pictures ($statusCode).');
    }
  }

  /// The address of [session]'s map pictures, for flutter_map.
  static String tileUrl(GoogleTileSession session) =>
      'https://$_host/v1/2dtiles/{z}/{x}/{y}'
      '?session=${session.token}&key=$_key';

  /// Google's copyright line for what is on screen, which must be shown
  /// with its pictures. Null when Google doesn't answer.
  static Future<String?> copyright(
    GoogleTileSession session, {
    required int zoom,
    required double north,
    required double south,
    required double east,
    required double west,
  }) async {
    String deg(double v, double limit) =>
        v.clamp(-limit, limit).toStringAsFixed(6);
    try {
      final response = await client
          .get(
            Uri.https(_host, '/tile/v1/viewport', {
              'session': session.token,
              'key': _key,
              'zoom': '$zoom',
              'north': deg(north, 89.9),
              'south': deg(south, 89.9),
              'east': deg(east, 179.99),
              'west': deg(west, 179.99),
            }),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      return (jsonDecode(response.body) as Map)['copyright'] as String?;
    } on Object {
      return null;
    }
  }

  /// Names map pictures in flutter_map's cache. Google's addresses carry
  /// the session and key, which change; the name keeps only the look and
  /// the place, so pictures still fresh by Google's Cache-Control are used
  /// again after a new session. Other addresses are named as flutter_map
  /// does.
  static String cacheKey(String url) {
    final uri = Uri.tryParse(url);
    final style = _styleOfToken[uri?.queryParameters['session']];
    if (uri == null || uri.host != _host || style == null) {
      return BuiltInMapCachingProvider.uuidTileKeyGenerator(url);
    }
    return BuiltInMapCachingProvider.uuidTileKeyGenerator(
      'https://$_host/$style${uri.path}',
    );
  }
}
