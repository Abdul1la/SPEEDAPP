import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/route_plan.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/api_client.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/utils/geo.dart';

const _settings = AppSettings(
  cameraDistances: [500, 300, 200, 100],
  bumpDistances: [300, 100],
  overSpeedTolerance: 5,
);

/// Where the side road we drive on passes level with the camera.
const _o = (36.86, 42.99);

SpeedPoint _cameraAt((double, double) p, [String id = 'cam']) => SpeedPoint(
  id: id,
  type: PointType.camera,
  lat: p.$1,
  lng: p.$2,
  speedLimit: 80,
);

/// A camera [m] meters east of our road (north-south through [_o]).
SpeedPoint _cameraEast(double m) =>
    _cameraAt(destinationPoint(_o.$1, _o.$2, 90, m));

/// A drive: one reading per second at [kmh], straight north through [_o]
/// from [before] meters south of it to [after] meters north. Returns the
/// warnings said and whether the warning banner ever showed.
({List<int> said, bool banner}) _driveNorth(
  AlertEngine engine,
  List<SpeedPoint> points, {
  double before = 900,
  double after = 300,
  double kmh = 60,
  bool Function(SpeedPoint p)? onRoute,
}) {
  final step = kmh / 3.6;
  final start = destinationPoint(_o.$1, _o.$2, 180, before);
  var t = DateTime(2026, 1, 1);
  final said = <int>[];
  var banner = false;
  for (double m = 0; m <= before + after; m += step) {
    final (lat, lng) = destinationPoint(start.$1, start.$2, 0, m);
    final r = engine.update(
      DriveSample(lat: lat, lng: lng, speedMps: step, heading: 0, time: t),
      points,
      _settings,
      onRoute: onRoute,
    );
    said.addAll([
      for (final e in r.events)
        if (e.kind == AlertEventKind.approach) e.distance,
    ]);
    banner |= r.active != null;
    t = t.add(const Duration(seconds: 1));
  }
  return (said: said, banner: banner);
}

/// A road: [straight] meters north from [from], then a bend of radius
/// [radius] to the right (east) for [bend] meters. One spot per [step]
/// meters, with the direction of travel there.
List<({double lat, double lng, double heading})> _roadWithBend(
  (double, double) from, {
  required double straight,
  required double radius,
  required double bend,
  double step = 16.7,
}) {
  final out = <({double lat, double lng, double heading})>[];
  var (lat, lng) = from;
  var heading = 0.0;
  for (double m = 0; m <= straight + bend; m += step) {
    out.add((lat: lat, lng: lng, heading: heading));
    if (m >= straight) heading += step / radius * 180 / 3.141592653589793;
    (lat, lng) = destinationPoint(lat, lng, heading, step);
  }
  return out;
}

void main() {
  group('a camera on the road beside ours (no route)', () {
    test('main road 55 m beside the side road we drive on: no warning', () {
      final r = _driveNorth(AlertEngine(), [_cameraEast(55)]);
      expect(r.said, isEmpty);
      expect(r.banner, isFalse);
    });

    test('a road 70 m away, slow in town: no warning', () {
      final r = _driveNorth(AlertEngine(), [_cameraEast(70)], kmh: 30);
      expect(r.said, isEmpty);
      expect(r.banner, isFalse);
    });

    test('a camera at the side of OUR road still warns at every distance', () {
      // Roadside pole, or the far side of a wide road.
      for (final m in [5.0, 12.0, 20.0]) {
        final r = _driveNorth(AlertEngine(), [_cameraEast(m)]);
        expect(r.said, [500, 300, 200, 100], reason: '$m m to the side');
        expect(r.banner, isTrue);
      }
    });

    test('nothing known yet (just started): warns as before', () {
      // Only 120 m of driving before the 100 m warning: not enough to know
      // the road is straight, so no point is left out.
      final r = _driveNorth(AlertEngine(), [_cameraEast(55)], before: 120);
      expect(r.said, isNotEmpty);
    });
  });

  group('cameras on a bend still warn', () {
    for (final radius in [250.0, 400.0, 1500.0]) {
      test('bend of radius ${radius.round()} m', () {
        final road = _roadWithBend(
          _o,
          straight: 900,
          radius: radius,
          bend: 600,
        );
        // The camera on the bend, 250 m into it.
        final at = road.indexWhere((p) => p.heading > 0) + (250 / 16.7).round();
        final cam = _cameraAt((road[at].lat, road[at].lng));
        final engine = AlertEngine();
        var t = DateTime(2026, 1, 1);
        final said = <int>[];
        for (final p in road) {
          final r = engine.update(
            DriveSample(
              lat: p.lat,
              lng: p.lng,
              speedMps: 16.7,
              heading: p.heading,
              time: t,
            ),
            [cam],
            _settings,
          );
          said.addAll([
            for (final e in r.events)
              if (e.kind == AlertEventKind.approach) e.distance,
          ]);
          t = t.add(const Duration(seconds: 1));
        }
        // Warned in time: the last warning is the 100 m one, and at least
        // one came before it.
        expect(said, isNotEmpty);
        expect(said.last, 100);
        expect(said.length, greaterThanOrEqualTo(2), reason: '$said');
      });
    }
  });

  group('with a route', () {
    test('a point not on the route: no warning, even straight ahead', () {
      final r = _driveNorth(AlertEngine(), [
        _cameraEast(10),
      ], onRoute: (p) => false);
      expect(r.said, isEmpty);
    });

    test('a point on the route warns, even if beside a straight road', () {
      final r = _driveNorth(AlertEngine(), [
        _cameraEast(55),
      ], onRoute: (p) => true);
      expect(r.said, [500, 300, 200, 100]);
    });

    test('route line check: near and far from it', () {
      final end = destinationPoint(_o.$1, _o.$2, 0, 2000);
      final route = RouteOption(
        distanceM: 2000,
        durationS: 200,
        summary: '',
        path: [(lat: _o.$1, lng: _o.$2), (lat: end.$1, lng: end.$2)],
        cameras: 0,
        bumps: 0,
        pointIds: const [],
        steps: const [],
      );
      final beside = destinationPoint(_o.$1, _o.$2, 90, 30);
      final mainRoad = destinationPoint(_o.$1, _o.$2, 90, 60);
      final past = destinationPoint(end.$1, end.$2, 0, 100);
      expect(route.isNear(beside.$1, beside.$2, 35), isTrue);
      expect(route.isNear(mainRoad.$1, mainRoad.$2, 35), isFalse);
      expect(route.isNear(past.$1, past.$2, 35), isFalse);
    });
  });

  group('the app, driving a route on the side road', () {
    test('main road cameras beside the route stay quiet', () async {
      final voice = _Voice();
      final app = await _onRoute(voice);
      // On the main road, 45 m from the route: too close to tell apart
      // without the route (it would warn at 500 m), not on the route.
      await app.addPoint(_cameraEast(45));
      await app.addPoint(
        _cameraAt(destinationPoint(_o.$1, _o.$2, 0, 600), 'on-route'),
      );
      _driveApp(app, xEast: 0, from: -700, to: 0);
      expect(voice.said, isEmpty, reason: 'main road camera');
      _driveApp(app, xEast: 0, from: 0, to: 700, t0: 100);
      expect(voice.said, [
        'on-route@500',
        'on-route@300',
        'on-route@200',
        'on-route@100',
      ]);
    });

    test('the driver took the main road instead: its cameras warn', () async {
      final voice = _Voice();
      final app = await _onRoute(voice);
      await app.addPoint(_cameraEast(60));
      // Driving up the main road, 60 m east of the route's side road.
      _driveApp(app, xEast: 60, from: -700, to: 100);
      expect(voice.said, contains('cam@100'));
    });
  });
}

// ---- The app with a route ---------------------------------------------------

class _Memory extends Storage {
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
}

/// Writes down what would be said: "point@distance".
class _Voice extends VoicePlayer {
  final said = <String>[];
  @override
  void announce(AlertEvent e) {
    if (e.kind == AlertEventKind.approach) {
      said.add('${e.point.id}@${e.distance}');
    }
  }

  @override
  void say(String text) {}
  @override
  Future<void> stopAll() async {}
}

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

/// The route: straight up the side road through [_o], 1 km each side.
final _routeStart = destinationPoint(_o.$1, _o.$2, 180, 1000);
final _routeEnd = destinationPoint(_o.$1, _o.$2, 0, 1000);

Future<AppController> _onRoute(_Voice voice) async {
  final server = MockClient((request) async {
    if (request.url.path != '/v1/routes') return http.Response('{}', 404);
    return http.Response(
      jsonEncode({
        'routes': [
          {
            'distanceM': 2000,
            'durationS': 200,
            'summary': 'Side road',
            'polyline': _encode([_routeStart, _routeEnd]),
            'cameras': 0,
            'bumps': 0,
            'pointIds': [],
            'steps': [],
          },
        ],
        'points': [],
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final app = AppController(
    storage: _Memory(),
    voice: voice,
    api: ApiClient(baseUrl: 'http://test', client: server),
  );
  app.debugGpsFix(
    DriveSample(
      lat: _routeStart.$1,
      lng: _routeStart.$2,
      speedMps: 0,
      time: DateTime(2026, 1, 1),
    ),
  );
  await app.planRoute(
    Place(
      id: 'D',
      name: 'Petrol station',
      address: '',
      lat: _routeEnd.$1,
      lng: _routeEnd.$2,
      kind: 'fuel',
    ),
  );
  app.startRoute();
  expect(app.routeActive, isTrue);
  return app;
}

/// Drives north at 60 km/h, [xEast] meters east of the side road, from
/// [from] to [to] meters past [_o] (south is negative).
void _driveApp(
  AppController app, {
  required double xEast,
  required double from,
  required double to,
  int t0 = 0,
}) {
  final line = destinationPoint(_o.$1, _o.$2, 90, xEast);
  var t = DateTime(2026, 1, 1, 0, 1).add(Duration(seconds: t0));
  for (var m = from; m <= to; m += 16.7) {
    final (lat, lng) = destinationPoint(
      line.$1,
      line.$2,
      m >= 0 ? 0 : 180,
      m.abs(),
    );
    app.debugGpsFix(
      DriveSample(lat: lat, lng: lng, speedMps: 16.7, heading: 0, time: t),
    );
    t = t.add(const Duration(seconds: 1));
  }
}
