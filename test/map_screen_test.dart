import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformViewCreatedCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/screens/map_screen.dart';
import 'package:new_project/screens/search_screen.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/api_client.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/utils/geo.dart';
import 'package:new_project/widgets/hud.dart';
import 'package:new_project/widgets/route_sheet.dart';
import 'package:new_project/widgets/ui.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _MemoryStorage extends Storage {
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
}

/// No sound in widget tests.
class _SilentVoice extends VoicePlayer {
  @override
  void announce(AlertEvent e) {}
  @override
  void say(String text) {}
  @override
  Future<void> stopAll() async {}
}

/// A Google Map that draws nothing (tests have no real map). It writes
/// down where the app moves the camera.
class _FakeMaps extends GoogleMapsFlutterPlatform {
  final cameraMoves = <CameraUpdate>[];

  /// The pins on the map now.
  final markerIds = <String>{};

  /// Taps and held fingers on the map, as the real map reports them.
  final taps = StreamController<MapTapEvent>.broadcast();
  final longPresses = StreamController<MapLongPressEvent>.broadcast();

  @override
  Widget buildViewWithConfiguration(
    int creationId,
    PlatformViewCreatedCallback onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) {
    markerIds
      ..clear()
      ..addAll([for (final m in mapObjects.markers) m.markerId.value]);
    return _FakeMapView(onCreated: () => onPlatformViewCreated(creationId));
  }

  @override
  Future<void> init(int mapId) async {}
  @override
  Future<void> updateMapConfiguration(
    MapConfiguration configuration, {
    required int mapId,
  }) async {}
  @override
  Future<void> updateMarkers(
    MarkerUpdates markerUpdates, {
    required int mapId,
  }) async {
    markerIds
      ..removeAll([for (final id in markerUpdates.markerIdsToRemove) id.value])
      ..addAll([for (final m in markerUpdates.markersToAdd) m.markerId.value]);
  }

  @override
  Future<void> updatePolygons(
    PolygonUpdates polygonUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> updatePolylines(
    PolylineUpdates polylineUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> updateCircles(
    CircleUpdates circleUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> updateHeatmaps(
    HeatmapUpdates heatmapUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> updateTileOverlays({
    required Set<TileOverlay> newTileOverlays,
    required int mapId,
  }) async {}
  @override
  Future<void> updateClusterManagers(
    ClusterManagerUpdates clusterManagerUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> updateGroundOverlays(
    GroundOverlayUpdates groundOverlayUpdates, {
    required int mapId,
  }) async {}
  @override
  Future<void> animateCamera(
    CameraUpdate cameraUpdate, {
    required int mapId,
  }) async => cameraMoves.add(cameraUpdate);
  @override
  Future<void> animateCameraWithConfiguration(
    CameraUpdate cameraUpdate,
    CameraUpdateAnimationConfiguration configuration, {
    required int mapId,
  }) async => cameraMoves.add(cameraUpdate);
  @override
  Future<void> moveCamera(
    CameraUpdate cameraUpdate, {
    required int mapId,
  }) async => cameraMoves.add(cameraUpdate);
  @override
  Future<String?> getStyleError({required int mapId}) async => null;
  @override
  Future<LatLngBounds> getVisibleRegion({required int mapId}) async =>
      LatLngBounds(
        southwest: const LatLng(36.85, 42.97),
        northeast: const LatLng(36.88, 43.0),
      );
  @override
  void dispose({required int mapId}) {}

  @override
  Stream<CameraMoveStartedEvent> onCameraMoveStarted({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<CameraMoveEvent> onCameraMove({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<CameraIdleEvent> onCameraIdle({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<MarkerTapEvent> onMarkerTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<InfoWindowTapEvent> onInfoWindowTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<MarkerDragStartEvent> onMarkerDragStart({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<MarkerDragEvent> onMarkerDrag({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<MarkerDragEndEvent> onMarkerDragEnd({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<PolylineTapEvent> onPolylineTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<PolygonTapEvent> onPolygonTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<CircleTapEvent> onCircleTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<PointOfInterestTapEvent> onPointOfInterestTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<MapTapEvent> onTap({required int mapId}) => taps.stream;
  @override
  Stream<MapLongPressEvent> onLongPress({required int mapId}) =>
      longPresses.stream;
  @override
  Stream<ClusterTapEvent> onClusterTap({required int mapId}) =>
      const Stream.empty();
  @override
  Stream<GroundOverlayTapEvent> onGroundOverlayTap({required int mapId}) =>
      const Stream.empty();
}

class _FakeMapView extends StatefulWidget {
  const _FakeMapView({required this.onCreated});
  final VoidCallback onCreated;

  @override
  State<_FakeMapView> createState() => _FakeMapViewState();
}

class _FakeMapViewState extends State<_FakeMapView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onCreated());
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFFEEEEEE), child: SizedBox.expand());
}

/// A point on the map away from the panels (between the search bar and
/// the speedometer).
const _onTheMap = Offset(195, 420);

late _FakeMaps _maps;

Future<AppController> _openMap(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  http.Client? server,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _maps = _FakeMaps();
  GoogleMapsFlutterPlatform.instance = _maps;
  // Recent searches (the search screen keeps them) in memory.
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final app = AppController(
    storage: _MemoryStorage(),
    voice: _SilentVoice(),
    api: server == null
        ? null
        : ApiClient(baseUrl: 'http://test', client: server),
  );
  app.debugGpsFix(
    DriveSample(
      lat: 36.8669,
      lng: 42.9885,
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
  expect(find.byTooltip('Following you'), findsOneWidget);
  return app;
}

/// How full the ring on the Follow me button is (0 when there's none).
double _ring(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find
        .descendant(
          of: find.byTooltip('Follow me'),
          matching: find.byType(CustomPaint),
        )
        .first,
  );
  final painter = paint.painter as dynamic;
  return painter == null ? 0 : (painter.progress.value as double);
}

void main() {
  testWidgets('moved map goes back to the car after 10 s untouched', (
    tester,
  ) async {
    await _openMap(tester);
    await tester.dragFrom(_onTheMap, const Offset(0, 150));
    await tester.pump();
    expect(find.byTooltip('Follow me'), findsOneWidget);
    final movesBefore = _maps.cameraMoves.length;

    // The ring on the button fills meanwhile.
    await tester.pump(const Duration(seconds: 5));
    expect(_ring(tester), closeTo(0.5, 0.05));
    await tester.pump(const Duration(seconds: 4));
    expect(find.byTooltip('Follow me'), findsOneWidget);
    expect(_ring(tester), closeTo(0.9, 0.05));

    await tester.pump(const Duration(seconds: 1, milliseconds: 100));
    expect(find.byTooltip('Following you'), findsOneWidget);
    // The camera went back to the car.
    expect(_maps.cameraMoves.length, greaterThan(movesBefore));
  });

  testWidgets('not while a finger is on the map; again 10 s after it lifts', (
    tester,
  ) async {
    await _openMap(tester);
    final finger = await tester.startGesture(_onTheMap);
    await finger.moveBy(const Offset(0, 120));
    await tester.pump();
    expect(find.byTooltip('Follow me'), findsOneWidget);

    // Looking around for a long time, finger still down.
    await tester.pump(const Duration(seconds: 15));
    expect(find.byTooltip('Follow me'), findsOneWidget);
    expect(_ring(tester), 0);

    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    // Touching again starts the 10 s again.
    await tester.tapAt(_onTheMap);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.byTooltip('Follow me'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4, milliseconds: 100));
    expect(find.byTooltip('Following you'), findsOneWidget);
  });

  testWidgets('waits while a sheet is open over the map', (tester) async {
    await _openMap(tester);
    await tester.dragFrom(_onTheMap, const Offset(0, 150));
    await tester.pump();
    showModalBottomSheet<void>(
      context: tester.element(find.byType(MapScreen)),
      builder: (_) => const SizedBox(height: 200, child: Text('A sheet')),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 12));
    expect(find.byTooltip('Follow me'), findsOneWidget);

    Navigator.pop(tester.element(find.text('A sheet')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byTooltip('Following you'), findsOneWidget);
  });

  testWidgets('Follow me button: back at once, the ring goes away', (
    tester,
  ) async {
    await _openMap(tester);
    await tester.dragFrom(_onTheMap, const Offset(0, 150));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byTooltip('Follow me'));
    await tester.pump();
    expect(find.byTooltip('Following you'), findsOneWidget);
    // Nothing happens later by itself.
    await tester.pump(const Duration(seconds: 12));
    expect(find.byTooltip('Following you'), findsOneWidget);
  });

  testWidgets('choosing a route: the map moves freely and the route stays', (
    tester,
  ) async {
    final app = await _openMap(tester, server: _routesServer());
    await _chooseRouteToSemel(tester);
    expect(find.text('To Semel'), findsOneWidget);
    // From where I am to there, at the top.
    expect(find.text('Your location'), findsOneWidget);
    final moves = _maps.cameraMoves.length;

    // Drag and look around (this used to close the routes and end them).
    await tester.dragFrom(const Offset(195, 250), const Offset(0, 120));
    await tester.pump();
    await tester.dragFrom(const Offset(195, 250), const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(find.text('To Semel'), findsOneWidget);
    expect(app.destination?.name, 'Semel');

    // Left alone, the map doesn't go back to the car while choosing.
    await tester.pump(const Duration(seconds: 12));
    expect(_maps.cameraMoves.length, moves);
    expect(find.text('To Semel'), findsOneWidget);

    // Close ends it.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(app.destination, isNull);
    expect(find.text('To Semel'), findsNothing);
  });

  testWidgets('Go in search: the best route starts at once', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _openMap(tester, server: _routesServer());
    await tester.tap(find.bySemanticsLabel('Search places'));
    await tester.pumpAndSettle();
    final go = find.bySemanticsLabel('Go to Semel');
    await tester.scrollUntilVisible(
      go,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(go);
    await tester.pumpAndSettle();
    // Driving there: no routes to choose from, no Start to tap.
    expect(app.destination?.name, 'Semel');
    expect(app.routeActive, isTrue);
    expect(find.text('Start'), findsNothing);
    semantics.dispose();
  });

  testWidgets('tap the map: go there, or add a camera or a bump there', (
    tester,
  ) async {
    final app = await _openMap(tester, server: _routesServer());
    const spot = LatLng(36.8700, 42.9950);

    // A tap: the menu, named after what is there. The map stops following
    // me and puts the spot in its middle, with a pin on it.
    _maps.taps.add(MapTapEvent(0, spot));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Mazi Mall'), findsOneWidget);
    expect(find.text('Go here'), findsOneWidget);
    expect(find.text('Add camera'), findsOneWidget);
    expect(_maps.markerIds, contains('_picked'));
    expect(find.byTooltip('Follow me'), findsOneWidget);
    expect(
      _maps.cameraMoves.last.toJson(),
      CameraUpdate.newLatLng(spot).toJson(),
    );

    // Add bump: the new point's form, there, already a speed bump.
    await tester.tap(find.text('Add bump'));
    await tester.pumpAndSettle();
    expect(find.text('New warning point'), findsOneWidget);
    expect(_maps.markerIds, isNot(contains('_picked')));
    expect(
      tester
          .widget<SegmentedControl<PointType>>(
            find.byType(SegmentedControl<PointType>),
          )
          .value,
      PointType.bump,
    );
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('New warning point'), findsNothing);

    // A finger held there: the same menu. Go here: the ways to the spot.
    _maps.longPresses.add(MapLongPressEvent(0, spot));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go here'));
    await tester.pumpAndSettle();
    expect(find.text('To Mazi Mall'), findsOneWidget);
    expect((app.destination!.lat, app.destination!.lng), (36.87, 42.995));
    expect(_maps.markerIds, contains('_destination'));
    expect(_maps.markerIds, isNot(contains('_picked')));

    // Closed without picking anything: nothing changes.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    _maps.taps.add(MapTapEvent(0, spot));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Go here'), findsNothing);
    expect(app.destination, isNull);
    expect(_maps.markerIds, isNot(contains('_picked')));
  });

  testWidgets('choosing a route: no camera or bump pins over the routes', (
    tester,
  ) async {
    final app = await _openMap(tester, server: _routesServer());
    await app.addPoint(
      const SpeedPoint(
        id: 'cam1',
        type: PointType.camera,
        lat: 36.8675,
        lng: 42.9890,
        speedLimit: 60,
      ),
    );
    await tester.pump();
    expect(_maps.markerIds, contains('cam1'));

    await _chooseRouteToSemel(tester);
    expect(find.text('To Semel'), findsOneWidget);
    // Only the destination (and the car): the routes are easy to see.
    expect(_maps.markerIds, isNot(contains('cam1')));
    expect(_maps.markerIds, contains('_destination'));

    // Closing the routes brings the pins back.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(_maps.markerIds, contains('cam1'));
    expect(_maps.markerIds, isNot(contains('_destination')));
  });

  testWidgets('camera ahead: its warning under the search bar and Settings', (
    tester,
  ) async {
    final app = await _openMap(tester);
    const cam = SpeedPoint(
      id: 'cam1',
      type: PointType.camera,
      lat: 36.8700,
      lng: 42.9885,
      speedLimit: 50,
    );
    await app.addPoint(cam);
    // Drive north towards it.
    var t = DateTime.now();
    for (var m = 400.0; m >= 100; m -= 10) {
      final (lat, lng) = destinationPoint(cam.lat, cam.lng, 180, m);
      app.debugGpsFix(
        DriveSample(lat: lat, lng: lng, speedMps: 10, heading: 0, time: t),
      );
      t = t.add(const Duration(seconds: 1));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.active?.point.id, 'cam1');
    expect(find.text('Speed camera'), findsOneWidget);

    // Search and Settings stay at the top, the warning just under them.
    expect(find.text('Where to?').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Settings').hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.text('Where to?')).bottom,
      lessThan(tester.getRect(find.text('Speed camera')).top),
    );
    // The warning stays clear of the speedometer row.
    expect(
      tester.getRect(find.byType(WarningBanner)).bottom,
      lessThan(tester.getRect(find.byTooltip('Mute')).top),
    );
    expect(tester.takeException(), isNull);

    // Search still opens with the warning on screen.
    await tester.tap(find.text('Where to?'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  testWidgets('13-inch iPad: cards on the leading side, the map around', (
    tester,
  ) async {
    await _openMap(tester, size: const Size(1376, 1032));
    expect(tester.takeException(), isNull);
    const column = 12 + 440.0; // margin + column width
    // What to know on the leading side: search at the top, the
    // speedometer and the next camera at the bottom.
    final search = tester.getRect(find.text('Where to?'));
    final gauge = tester.getRect(find.byType(SpeedGauge));
    for (final r in [search, gauge]) {
      expect(r.left, greaterThanOrEqualTo(12));
      expect(r.right, lessThan(column));
    }
    expect(search.top, lessThan(100));
    expect(gauge.bottom, greaterThan(1032 - 200));
    // What to tap on the far side: Add, big, in the bottom corner.
    final add = tester.getRect(find.bySemanticsLabel(RegExp('^Add a camera')));
    expect(add.right, closeTo(1376 - 12, 1));
    expect(add.bottom, closeTo(1032 - 12, 1));
    expect(add.height, greaterThanOrEqualTo(56));
    // Between them, the map: a touch there reaches it.
    final between = Offset(200, (search.bottom + gauge.top) / 2);
    expect(
      tester
          .hitTestOnBinding(between)
          .path
          .any(
            (e) => e.target == tester.renderObject(find.byType(_FakeMapView)),
          ),
      isTrue,
    );
    // The map buttons: at the map's far edge, halfway down the space
    // above Add.
    final follow = tester.getRect(find.byTooltip('Following you'));
    expect(follow.right, greaterThan(1376 - 12 - 60));
    expect(follow.right, lessThanOrEqualTo(1376 - 12));
    final mute = tester.getRect(find.byTooltip('Mute'));
    expect((mute.top + follow.bottom) / 2, closeTo(add.top / 2, 2));
    expect(follow.bottom, lessThan(add.top));
    // The car is followed in the map between the cards and the buttons.
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.padding.left, column + 8);
    expect(map.padding.right, greaterThanOrEqualTo(1376 - follow.left));
  });

  testWidgets('phone: the panels across the screen, as before', (tester) async {
    await _openMap(tester);
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.padding.left, 0);
    // The Add button at the far side of the full-width bar.
    expect(tester.getRect(find.text('Add')).right, greaterThan(300));
  });

  testWidgets('13-inch iPad: the ways to go in a card under From/To', (
    tester,
  ) async {
    final app = await _openMap(
      tester,
      size: const Size(1032, 1376),
      server: _routesServer(),
    );
    await _chooseRouteToSemel(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('To Semel'), findsOneWidget);
    // Under From/To, on the leading side; no speedometer meanwhile.
    final card = tester.getRect(find.byType(RoutePanel));
    expect(card.left, greaterThanOrEqualTo(12));
    expect(card.right, lessThanOrEqualTo(12 + 440));
    expect(card.top, greaterThan(tester.getRect(find.text('Semel')).bottom));
    expect(card.bottom, lessThanOrEqualTo(1376 - 12));
    expect(find.byType(SpeedGauge), findsNothing);
    expect(find.text('Start').hitTestable(), findsWidgets);
    // The routes fit in the map beside the sidebar, not under it.
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.padding.left, 12 + 440.0 + 8);
    expect(map.padding.bottom, lessThan(100));
    // Dragging the map keeps the route here too.
    await tester.dragFrom(const Offset(700, 600), const Offset(-150, 80));
    await tester.pumpAndSettle();
    expect(app.destination?.name, 'Semel');
  });
}

// ---- Choosing a route, and tablets -----------------------------------------

/// Google polyline encoding (precision 6), as the server sends routes.
String _encode(List<(double, double)> path) {
  final out = StringBuffer();
  var pLat = 0;
  var pLng = 0;
  void put(int v) {
    var n = v < 0 ? ~(v << 1) : v << 1;
    while (n >= 0x20) {
      out.writeCharCode((0x20 | (n & 0x1f)) + 63);
      n >>= 5;
    }
    out.writeCharCode(n + 63);
  }

  for (final (lat, lng) in path) {
    final la = (lat * 1e6).round();
    final ln = (lng * 1e6).round();
    put(la - pLat);
    put(ln - pLng);
    pLat = la;
    pLng = ln;
  }
  return out.toString();
}

/// A server that knows one way to anywhere: straight there.
http.Client _routesServer() => MockClient((request) async {
  // A spot tapped on the map: a mall is there.
  if (request.url.path == '/v1/places/at') {
    return http.Response(
      jsonEncode({
        'place': {
          'id': 'N9',
          'name': 'Mazi Mall',
          'address': 'Duhok, Iraq',
          'lat': 36.8701,
          'lng': 42.9951,
          'kind': 'mall',
        },
      }),
      200,
    );
  }
  if (request.url.path != '/v1/routes') return http.Response('{}', 404);
  final from = request.url.queryParameters['from']!.split(',');
  final to = request.url.queryParameters['to']!.split(',');
  final a = (double.parse(from[0]), double.parse(from[1]));
  final b = (double.parse(to[0]), double.parse(to[1]));
  final meters = distanceMeters(a.$1, a.$2, b.$1, b.$2).round();
  return http.Response(
    jsonEncode({
      'routes': [
        {
          'distanceM': meters,
          'durationS': meters ~/ 15,
          'summary': 'Zakho Road',
          'polyline': _encode([a, b]),
          'cameras': 0,
          'bumps': 0,
          'mobiles': 0,
          'pointIds': [],
          'steps': [],
        },
      ],
      'points': [],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

/// Search, pick the suggested town Semel: its routes and the panel open.
Future<void> _chooseRouteToSemel(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Search places'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text('Semel'),
    300,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text('Semel'));
  await tester.pumpAndSettle();
}
