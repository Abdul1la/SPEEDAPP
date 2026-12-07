import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:new_project/app_controller.dart';
import 'package:new_project/map/google_tiles.dart';
import 'package:new_project/map/map_engine.dart';
import 'package:new_project/map/osm_map.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/screens/map_screen.dart';
import 'package:new_project/screens/settings_screen.dart' show mapSourceNote;
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/theme/app_theme.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// A 1 x 1 clear PNG: map pictures and pin pictures in tests.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Map pictures without the network.
class _BlankTiles extends fm.TileProvider {
  @override
  ImageProvider getImage(
    fm.TileCoordinates coordinates,
    fm.TileLayer options,
  ) => MemoryImage(_png);
}

class _MemoryStorage extends Storage {
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
}

class _SilentVoice extends VoicePlayer {
  @override
  void announce(AlertEvent e) {}
  @override
  void say(String text) {}
  @override
  Future<void> stopAll() async {}
}

const _duhok = LatLng(36.8669, 42.9885);

/// An 800 x 600 OpenStreetMap map; [padding] as the map screen gives it.
Future<(OsmMapState, MapHandle)> _openOsm(
  WidgetTester tester, {
  EdgeInsets padding = EdgeInsets.zero,
  Set<Marker> markers = const {},
  Set<Polyline> polylines = const {},
  void Function(LatLng)? onLongPress,
  MapTiles tiles = MapTiles.openStreetMap,
}) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  MapHandle? handle;
  await tester.pumpWidget(
    MaterialApp(
      home: OsmMap(
        initialCameraPosition: const CameraPosition(target: _duhok, zoom: 15),
        look: MapLook.light,
        tiles: tiles,
        padding: padding,
        markers: markers,
        polylines: polylines,
        onMapCreated: (m) => handle = m,
        onLongPress: onLongPress,
      ),
    ),
  );
  await tester.pump();
  expect(handle, isNotNull, reason: 'the map says when it is ready');
  return (tester.state<OsmMapState>(find.byType(OsmMap)), handle!);
}

/// Google's Map Tiles API, as far as the app uses it: sessions (numbered
/// tok1, tok2, ...; [refuse] says no as Google does without billing) and
/// the copyright line.
class _FakeGoogle {
  _FakeGoogle({
    this.refuse = false,
    this.needsIdentity = false,
    this.expiresIn = const Duration(days: 14),
  });
  final bool refuse;

  /// A key limited to the Android app: Google wants its identity.
  final bool needsIdentity;
  Duration expiresIn;
  final requests = <http.Request>[];

  http.Client get client => MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/v1/createSession') {
      if (needsIdentity && request.headers['X-Android-Package'] == null) {
        return http.Response(
          '{"error":{"code":403,"message":"Requests from this Android '
          'client application <empty> are blocked.",'
          '"status":"PERMISSION_DENIED"}}',
          403,
        );
      }
      if (refuse) {
        return http.Response(
          '{"error":{"code":403,"message":"Billing is off",'
          '"status":"PERMISSION_DENIED"}}',
          403,
        );
      }
      final expiry = DateTime.now().add(expiresIn).millisecondsSinceEpoch;
      return http.Response(
        jsonEncode({
          'session': 'tok${requests.length}',
          'expiry': '${expiry ~/ 1000}',
          'tileWidth': 256,
          'tileHeight': 256,
          'imageFormat': 'png',
        }),
        200,
      );
    }
    if (request.url.path == '/tile/v1/viewport') {
      return http.Response('{"copyright":"Map data ©2026 Google"}', 200);
    }
    return http.Response('', 404);
  });
}

Offset _onScreen(OsmMapState map, LatLng p) =>
    map.camera.latLngToScreenOffset(ll.LatLng(p.latitude, p.longitude));

void main() {
  final realClient = GoogleTiles.client;
  setUp(() => OsmMap.tileProvider = _BlankTiles());
  tearDown(() {
    OsmMap.tileProvider = null;
    MapEngine.googleWorks = true;
    GoogleTiles.reset();
    GoogleTiles.client = realClient;
  });

  group('which map', () {
    test('Automatic: Google\'s map where it runs, else drawn by the app', () {
      MapEngine.googleWorks = true;
      expect(MapEngine.drawsMapItself(MapSource.auto), isFalse);
      expect(MapEngine.drawsMapItself(MapSource.openStreetMap), isTrue);
      // No key (not Android): Google's own map.
      expect(MapEngine.drawsMapItself(MapSource.google), isFalse);
      GoogleTiles.configure(key: 'k');
      expect(MapEngine.drawsMapItself(MapSource.google), isTrue);
      MapEngine.googleWorks = false; // a BYD car screen
      expect(MapEngine.drawsMapItself(MapSource.auto), isTrue);
      expect(MapEngine.tilesFor(MapSource.auto), MapTiles.google);
      expect(MapEngine.tilesFor(MapSource.google), MapTiles.google);
      expect(
        MapEngine.tilesFor(MapSource.openStreetMap),
        MapTiles.openStreetMap,
      );
    });

    test('the choice stays on this device: not in the backup', () {
      const s = AppSettings(mapSource: MapSource.openStreetMap);
      expect(
        AppSettings.fromJson(s.toJson()).mapSource,
        MapSource.openStreetMap,
      );
      expect(s.toBackupJson().containsKey('mapSource'), isFalse);
      // A phone's backup, restored on the car, keeps the car's choice.
      final phone = const AppSettings(mapSource: MapSource.google).toJson();
      expect(s.restoredFrom(phone).mapSource, MapSource.openStreetMap);
    });
  });

  group('Google map pictures', () {
    test('a session: the key, the app\'s identity, the look', () async {
      final google = _FakeGoogle();
      GoogleTiles.client = google.client;
      GoogleTiles.configure(key: 'k', package: 'app.id', cert: 'AB12');
      expect(GoogleTiles.status.value, GoogleTilesStatus.untried);
      final session = await GoogleTiles.open(
        'dark@2x',
        styles: '[{"stylers":[{"invert_lightness":true}]}]',
        highDpi: true,
      );
      expect(session?.token, 'tok1');
      expect(GoogleTiles.status.value, GoogleTilesStatus.working);
      final ask = google.requests.single;
      expect(ask.url.host, 'tile.googleapis.com');
      expect(ask.url.queryParameters['key'], 'k');
      // A key not limited to the app: no app identity (Google would answer
      // "not found" to it).
      expect(ask.headers.containsKey('X-Android-Package'), isFalse);
      expect(GoogleTiles.headers, isEmpty);
      final body = jsonDecode(ask.body) as Map;
      expect(body['mapType'], 'roadmap');
      expect(body['scale'], 'scaleFactor2x');
      expect(body['highDpi'], isTrue);
      expect(body['styles'], [
        {
          'stylers': [
            {'invert_lightness': true},
          ],
        },
      ]);
      expect(
        GoogleTiles.tileUrl(session!),
        'https://tile.googleapis.com/v1/2dtiles/{z}/{x}/{y}?session=tok1&key=k',
      );
      // Open already: Google isn't asked again.
      expect(await GoogleTiles.open('dark@2x'), same(session));
      expect(google.requests, hasLength(1));
    });

    test('a key limited to the app: asked again with its identity', () async {
      final google = _FakeGoogle(needsIdentity: true);
      GoogleTiles.client = google.client;
      GoogleTiles.configure(key: 'k', package: 'app.id', cert: 'AB12');
      expect(await GoogleTiles.open('light'), isNotNull);
      expect(google.requests, hasLength(2));
      final second = google.requests.last;
      expect(second.headers['X-Android-Package'], 'app.id');
      expect(second.headers['X-Android-Cert'], 'AB12');
      // The map pictures are asked for with it too.
      expect(GoogleTiles.headers, {
        'X-Android-Package': 'app.id',
        'X-Android-Cert': 'AB12',
      });
      // Next sessions send it straight away.
      await GoogleTiles.open('dark');
      expect(google.requests, hasLength(3));
    });

    test('a new session keeps the pictures already on the device', () async {
      final google = _FakeGoogle(expiresIn: const Duration(minutes: 30));
      GoogleTiles.client = google.client;
      GoogleTiles.configure(key: 'k');
      final first = await GoogleTiles.open('light');
      // Ends within the hour: a new one is opened.
      final second = await GoogleTiles.open('light');
      expect(first!.token, isNot(second!.token));
      String url(String token, [String place = '15/20293/12770']) =>
          'https://tile.googleapis.com/v1/2dtiles/$place?session=$token&key=k';
      expect(
        GoogleTiles.cacheKey(url(first.token)),
        GoogleTiles.cacheKey(url(second.token)),
      );
      expect(
        GoogleTiles.cacheKey(url(first.token)),
        isNot(GoogleTiles.cacheKey(url(first.token, '15/20293/12771'))),
      );
      // Other map pictures keep flutter_map's own names.
      const osm = 'https://tile.openstreetmap.org/15/20293/12770.png';
      expect(
        GoogleTiles.cacheKey(osm),
        fm.BuiltInMapCachingProvider.uuidTileKeyGenerator(osm),
      );
    });

    test(
      'Google says no (billing off): OpenStreetMap, and how to fix',
      () async {
        final google = _FakeGoogle(refuse: true);
        GoogleTiles.client = google.client;
        GoogleTiles.configure(key: 'k');
        expect(await GoogleTiles.open('light'), isNull);
        expect(GoogleTiles.status.value, GoogleTilesStatus.refused);
        expect(GoogleTiles.refusal, contains('Billing is off'));
        // Not asked again straight away.
        expect(await GoogleTiles.open('light'), isNull);
        expect(google.requests, hasLength(1));
        MapEngine.googleWorks = false;
        final note = mapSourceNote(MapSource.auto);
        expect(note, contains('no Google Play services'));
        expect(note, contains('turn on billing and the "Map Tiles API"'));
        expect(note, contains('Billing is off'));
      },
    );

    testWidgets('the map draws Google\'s pictures, with its credit line', (
      tester,
    ) async {
      final google = _FakeGoogle();
      GoogleTiles.client = google.client;
      GoogleTiles.configure(key: 'k');
      await _openOsm(tester, tiles: MapTiles.google);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final layer = tester.widget<fm.TileLayer>(find.byType(fm.TileLayer));
      expect(layer.urlTemplate, contains('tile.googleapis.com'));
      expect(layer.urlTemplate, contains('session=tok1'));
      expect(find.text('Google Maps · Map data ©2026 Google'), findsOneWidget);
      final viewport = google.requests.last.url;
      expect(viewport.path, '/tile/v1/viewport');
      expect(viewport.queryParameters['zoom'], '15');

      // Google stops sending pictures (say billing turned off): the map
      // shows OpenStreetMap.
      GoogleTiles.pictureFailed(403);
      await tester.pump();
      expect(
        tester.widget<fm.TileLayer>(find.byType(fm.TileLayer)).urlTemplate,
        contains('openstreetmap'),
      );
      expect(find.text(OsmMap.attribution), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('OpenStreetMap map', () {
    testWidgets('a place goes to the middle of the part panels leave free', (
      tester,
    ) async {
      // A side column covers the left half (as on the car screen).
      final (map, handle) = await _openOsm(
        tester,
        padding: const EdgeInsets.only(left: 400),
      );
      const zakho = LatLng(37.1434, 42.6823);
      await handle.animateCamera(CameraUpdate.newLatLngZoom(zakho, 14));
      await tester.pumpAndSettle();
      final at = _onScreen(map, zakho);
      expect(at.dx, closeTo(600, 0.5));
      expect(at.dy, closeTo(300, 0.5));
      expect(map.camera.zoom, closeTo(14, 0.001));
    });

    testWidgets('bearing turns the map: driving east, east is up', (
      tester,
    ) async {
      final (map, handle) = await _openOsm(tester);
      await handle.animateCamera(
        CameraUpdate.newCameraPosition(
          const CameraPosition(target: _duhok, zoom: 16, bearing: 90),
        ),
        duration: const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      final here = _onScreen(map, _duhok);
      final east = _onScreen(
        map,
        LatLng(_duhok.latitude, _duhok.longitude + 0.001),
      );
      expect(here.dx, closeTo(400, 0.5));
      // 0.001° is 47 px at this zoom.
      expect(east.dy, closeTo(here.dy - 47, 1), reason: 'east is above');
      expect(east.dx, closeTo(here.dx, 0.5));
    });

    testWidgets('whole route: fits in the free part, north up', (tester) async {
      final (map, handle) = await _openOsm(
        tester,
        padding: const EdgeInsets.only(left: 400),
      );
      await handle.animateCamera(
        CameraUpdate.newCameraPosition(
          const CameraPosition(target: _duhok, zoom: 16, bearing: 120),
        ),
      );
      await tester.pumpAndSettle();
      const sw = LatLng(36.80, 42.90);
      const ne = LatLng(36.95, 43.10);
      await handle.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(southwest: sw, northeast: ne),
          56,
        ),
      );
      await tester.pumpAndSettle();
      expect(map.camera.rotation % 360, closeTo(0, 0.001));
      for (final corner in [sw, ne]) {
        final at = _onScreen(map, corner);
        expect(at.dx, inInclusiveRange(400 + 55, 800 - 55));
        expect(at.dy, inInclusiveRange(55, 600 - 55));
      }
      // What the map screen loads pins for: what is on screen.
      final seen = await handle.getVisibleRegion();
      expect(seen.contains(sw) && seen.contains(ne), isTrue);
    });

    testWidgets('pins: the picture stands on its point, and taps work', (
      tester,
    ) async {
      var tapped = 0;
      final (map, _) = await _openOsm(
        tester,
        markers: {
          Marker(
            markerId: const MarkerId('camera'),
            position: _duhok,
            icon: BitmapDescriptor.bytes(_png, width: 40, height: 50),
            anchor: const Offset(0.5, 1),
            onTap: () => tapped++,
          ),
        },
      );
      final pin = tester.getRect(find.byType(Image));
      final point = _onScreen(map, _duhok);
      expect(pin.size, const Size(40, 50));
      expect(pin.bottomCenter.dx, closeTo(point.dx, 0.5));
      expect(pin.bottomCenter.dy, closeTo(point.dy, 0.5));
      await tester.tapAt(pin.center);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped, 1);
    });

    testWidgets('a route line is tapped to choose it', (tester) async {
      var chosen = 0;
      await _openOsm(
        tester,
        polylines: {
          Polyline(
            polylineId: const PolylineId('route1'),
            points: [
              LatLng(_duhok.latitude, _duhok.longitude - 0.01),
              LatLng(_duhok.latitude, _duhok.longitude + 0.01),
            ],
            width: 7,
            consumeTapEvents: true,
            onTap: () => chosen++,
          ),
        },
      );
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(chosen, 1);
    });

    testWidgets('holding a finger on the map gives that place', (tester) async {
      LatLng? held;
      await _openOsm(tester, onLongPress: (at) => held = at);
      await tester.longPressAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(held, isNotNull);
      expect(held!.latitude, closeTo(_duhok.latitude, 1e-6));
      expect(held!.longitude, closeTo(_duhok.longitude, 1e-6));
    });
  });

  testWidgets('car screen without Google Play services: the map is drawn '
      'from OpenStreetMap, on the car', (tester) async {
    MapEngine.googleWorks = false;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final app = AppController(storage: _MemoryStorage(), voice: _SilentVoice());
    app.debugGpsFix(
      DriveSample(
        lat: _duhok.latitude,
        lng: _duhok.longitude,
        speedMps: 0,
        heading: 0,
        time: DateTime.now(),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: MapScreen(app: app),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(OsmMap), findsOneWidget);
    expect(find.byType(GoogleMap), findsNothing);
    expect(find.text(OsmMap.attribution), findsOneWidget);
    // Following the car: it is in the middle, across the screen.
    final map = tester.state<OsmMapState>(find.byType(OsmMap));
    final car = _onScreen(map, _duhok);
    expect(car.dx, closeTo(195, 1));
    expect(car.dy, inExclusiveRange(150, 844 / 2));
    await tester.pumpWidget(const SizedBox());
  });
}
