import 'dart:async';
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
import 'package:new_project/services/route_voice.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/utils/geo.dart';

/// Google polyline encoder (precision 6), the inverse of decodePolyline.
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

class _MemoryStorage extends Storage {
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
}

/// Writes down what the voice would say (unit tests have no audio).
class _Voice extends VoicePlayer {
  final said = <String>[];
  @override
  void say(String text) => said.add(text);
  @override
  void announce(AlertEvent e) {}
}

const _start = (36.8669, 42.9885);
final _zakhoAt = destinationPoint(_start.$1, _start.$2, 0, 5000);
final _zakho = Place(
  id: 'Z',
  name: 'Zakho',
  address: 'Duhok',
  lat: _zakhoAt.$1,
  lng: _zakhoAt.$2,
  kind: 'town',
);

/// A fake server: a straight road from wherever the car asks from to the
/// destination, with a turn 300 m after the start.
class _Server {
  bool offline = false;
  Completer<void>? hold;
  final asked = <(double, double)>[];

  /// The car's heading sent with each request ('' when none).
  final headings = <String>[];

  late final http.Client client = MockClient((request) async {
    if (request.url.path != '/v1/routes') return http.Response('{}', 404);
    final from = request.url.queryParameters['from']!
        .split(',')
        .map(double.parse)
        .toList();
    asked.add((from[0], from[1]));
    headings.add(request.url.queryParameters['heading'] ?? '');
    await hold?.future;
    if (offline) throw http.ClientException('offline');
    final to = (_zakho.lat, _zakho.lng);
    return http.Response(
      jsonEncode({
        'routes': [
          {
            'distanceM': 5000,
            'durationS': 600,
            'summary': 'Zakho Road',
            'polyline': _encode([(from[0], from[1]), to]),
            'cameras': 0,
            'bumps': 0,
            'pointIds': [],
            'steps': [
              {
                'instruction': 'Head north on Zakho Road',
                'type': 'depart',
                'modifier': '',
                'name': 'Zakho Road',
                'distanceM': 300,
                'durationS': 20,
                'lat': from[0],
                'lng': from[1],
              },
              {
                'instruction': 'Turn right onto ڕێکا زاخۆ',
                'type': 'turn',
                'modifier': 'right',
                'name': 'ڕێکا زاخۆ',
                'distanceM': 4700,
                'durationS': 580,
                'lat': from[0],
                'lng': from[1],
              },
              {
                'instruction': 'Arrive at your destination',
                'type': 'arrive',
                'modifier': '',
                'name': '',
                'distanceM': 0,
                'durationS': 0,
                'lat': to.$1,
                'lng': to.$2,
              },
            ],
          },
        ],
        'points': [],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

DriveSample _at((double, double) p, DateTime t, {double kmh = 50}) =>
    DriveSample(
      lat: p.$1,
      lng: p.$2,
      speedMps: kmh / 3.6,
      heading: 90,
      time: t,
    );

/// Lets the fake server answer.
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

/// Starts a route to Zakho and drives 1 km along it. Returns the time.
Future<DateTime> _onTheRoute(AppController app) async {
  final t = DateTime(2026, 1, 1);
  app.debugGpsFix(_at(_start, t));
  await app.planRoute(_zakho);
  app.startRoute();
  final along = destinationPoint(_start.$1, _start.$2, 0, 1000);
  app.debugGpsFix(_at(along, t.add(const Duration(minutes: 1))));
  expect(app.offRoute, isFalse);
  return t.add(const Duration(minutes: 1));
}

/// A wrong turn: east, away from the route, one reading per second.
(double, double) _wrongWay(int second) {
  final along = destinationPoint(_start.$1, _start.$2, 0, 1000);
  return destinationPoint(along.$1, along.$2, 90, 100 + second * 14.0);
}

void main() {
  group('what the voice says', () {
    test('distances and times', () {
      expect(spokenDistance(40), '50 meters');
      expect(spokenDistance(320), '300 meters');
      expect(spokenDistance(1000), '1 kilometer');
      expect(spokenDistance(1540), '1.5 kilometers');
      expect(spokenDistance(12400), '12 kilometers');
      expect(spokenDuration(30), '1 minute');
      expect(spokenDuration(2820), '47 minutes');
      expect(spokenDuration(3900), '1 hour 5 minutes');
      expect(spokenDuration(7200), '2 hours');
    });

    test('road names in another alphabet are left out', () {
      expect(speakable('Head north on Zakho Road'), 'Head north on Zakho Road');
      expect(speakable('Turn right onto ڕێکا زاخۆ'), 'Turn right');
      expect(
        speakable('Take the 2nd exit onto ڕێکا زاخۆ'),
        'Take the 2nd exit',
      );
      expect(speakable('ڕێکا زاخۆ'), isNull);
      expect(speakable(''), isNull);
    });

    test('a new route: time, which way, the first turn', () {
      RouteOption route(List<RouteStep> steps) => RouteOption(
        distanceM: 5000,
        durationS: 2820,
        summary: '',
        path: const [],
        cameras: 0,
        bumps: 0,
        pointIds: const [],
        steps: steps,
      );
      RouteStep step(String text, int m, [String type = 'turn']) => RouteStep(
        instruction: text,
        type: type,
        modifier: '',
        name: '',
        distanceM: m,
        durationS: 0,
        lat: 0,
        lng: 0,
      );
      expect(
        newRouteSentence(
          route([
            step('Head south on Zakho Road', 320, 'depart'),
            step('Make a U-turn', 4000),
          ]),
          'Zakho',
        ),
        'New route to Zakho: 47 minutes. Head south on Zakho Road. '
        'In 300 meters, make a U-turn.',
      );
      // The first turn is far away: only which way to start.
      expect(
        newRouteSentence(
          route([step('Head north', 9000, 'depart'), step('Turn left', 100)]),
          'Zakho',
        ),
        'New route to Zakho: 47 minutes. Head north.',
      );
      // A destination name the voice can't read.
      expect(
        newRouteSentence(route(const []), 'زاخۆ'),
        'New route: 47 minutes.',
      );
    });
  });

  test('leaving the route: says it and drives on to Zakho a new way', () async {
    final server = _Server();
    final voice = _Voice();
    final app = AppController(
      storage: _MemoryStorage(),
      voice: voice,
      api: ApiClient(baseUrl: 'http://test', client: server.client),
    );
    final messages = <String>[];
    final sub = app.messages.listen(messages.add);
    var t = await _onTheRoute(app);
    expect(server.asked, hasLength(1));

    // A wrong turn. Not at once (a GPS jump)…
    for (var i = 0; i < 5; i++) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(i), t));
    }
    expect(app.offRoute, isFalse);
    expect(voice.said, isEmpty);
    // …but after 5 s away from the route.
    var i = 5;
    while (!app.offRoute) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(i++), t));
    }
    expect(voice.said, ['You left the route. Finding a new way to Zakho.']);
    expect(app.rerouting, isTrue);

    await _settle();
    // A new route from where the car is now.
    expect(server.asked, hasLength(2));
    final here = _wrongWay(i - 1);
    expect(
      distanceMeters(
        server.asked.last.$1,
        server.asked.last.$2,
        here.$1,
        here.$2,
      ),
      lessThan(1),
    );
    // It starts the way the car is driving (east), not turning back.
    expect(server.headings.last, '90');
    expect(app.rerouting, isFalse);
    expect(app.routeActive, isTrue);
    expect(app.offRoute, isFalse);
    expect(app.destination, _zakho);
    expect(
      voice.said.last,
      'New route to Zakho: 10 minutes. Head north on Zakho Road. '
      'In 300 meters, turn right.',
    );
    expect(messages, ['New route to Zakho']);

    // Driving on the new route: no more messages.
    t = t.add(const Duration(seconds: 1));
    final onNew = destinationPoint(here.$1, here.$2, 0, 14);
    app.debugGpsFix(_at(onNew, t));
    expect(app.offRoute, isFalse);
    expect(voice.said, hasLength(2));
    await sub.cancel();
  });

  test('parked off the route: no new route until driving', () async {
    final server = _Server();
    final voice = _Voice();
    final app = AppController(
      storage: _MemoryStorage(),
      voice: voice,
      api: ApiClient(baseUrl: 'http://test', client: server.client),
    );
    var t = await _onTheRoute(app);
    // At a petrol station 150 m off the road.
    for (var i = 0; i < 20; i++) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(4), t, kmh: 0));
    }
    expect(app.offRoute, isTrue);
    await _settle();
    expect(server.asked, hasLength(1));
    expect(voice.said, isEmpty);

    // Driving off again (still away from the route): a new route.
    t = t.add(const Duration(seconds: 1));
    app.debugGpsFix(_at(_wrongWay(5), t, kmh: 30));
    await _settle();
    expect(server.asked, hasLength(2));
    expect(app.offRoute, isFalse);
  });

  test('no internet: says it once, tries again every 15 s', () async {
    final server = _Server();
    final voice = _Voice();
    final app = AppController(
      storage: _MemoryStorage(),
      voice: voice,
      api: ApiClient(baseUrl: 'http://test', client: server.client),
    );
    final messages = <String>[];
    final sub = app.messages.listen(messages.add);
    var t = await _onTheRoute(app);
    server.offline = true;

    // 45 s the wrong way without internet.
    for (var i = 0; i < 45; i++) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(i), t));
      await _settle();
    }
    // Tried at 5 s, 20 s and 35 s; said once.
    expect(server.asked, hasLength(4));
    expect(voice.said, [
      'You left the route. Finding a new way to Zakho.',
      'No internet for a new route. Go back to the route if you can.',
    ]);
    expect(messages, ['You left the route · no internet for a new one']);
    expect(app.offRoute, isTrue);
    expect(app.routeActive, isTrue);

    // Internet is back: the next try finds the way.
    server.offline = false;
    var i = 45;
    while (server.asked.length < 5) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(i++), t));
      await _settle();
    }
    expect(app.offRoute, isFalse);
    expect(voice.said.last, startsWith('New route to Zakho'));
    expect(messages.last, 'New route to Zakho');
    await sub.cancel();
  });

  test('standing still: the route may start any way', () async {
    final server = _Server();
    final app = AppController(
      storage: _MemoryStorage(),
      voice: _Voice(),
      api: ApiClient(baseUrl: 'http://test', client: server.client),
    );
    final t = DateTime(2026, 1, 1);
    app.debugGpsFix(_at(_start, t, kmh: 0));
    await app.planRoute(_zakho);
    expect(server.headings.single, '');
    // Driving: the way the car is going.
    app.debugGpsFix(_at(_start, t.add(const Duration(seconds: 1)), kmh: 40));
    await app.planRoute(_zakho);
    expect(server.headings.last, '90');
  });

  test('route ended while a new one is found: it stays ended', () async {
    final server = _Server();
    final voice = _Voice();
    final app = AppController(
      storage: _MemoryStorage(),
      voice: voice,
      api: ApiClient(baseUrl: 'http://test', client: server.client),
    );
    var t = await _onTheRoute(app);
    server.hold = Completer<void>();
    var i = 0;
    while (!app.rerouting) {
      t = t.add(const Duration(seconds: 1));
      app.debugGpsFix(_at(_wrongWay(i++), t));
    }
    app.endRoute(); // the driver closes the route meanwhile
    server.hold!.complete();
    await _settle();
    expect(app.routeActive, isFalse);
    expect(app.destination, isNull);
    expect(app.routeOptions, isEmpty);
    expect(voice.said, ['You left the route. Finding a new way to Zakho.']);
  });
}
