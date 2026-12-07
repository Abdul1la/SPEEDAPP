import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/next_turn.dart';
import 'package:new_project/models/route_plan.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/api_client.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/utils/geo.dart';
import 'package:new_project/widgets/nav_banner.dart';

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

RouteStep _step(String type, String modifier, int m, [String name = '']) =>
    RouteStep(
      instruction: switch (type) {
        'depart' => 'Head east on $name',
        'arrive' => 'Arrive at your destination',
        _ => 'Turn $modifier onto $name',
      },
      type: type,
      modifier: modifier,
      name: name,
      distanceM: m,
      durationS: m ~/ 10,
      lat: 0,
      lng: 0,
    );

RouteOption _route(List<RouteStep> steps) => RouteOption(
  distanceM: steps.fold(0, (sum, s) => sum + s.distanceM),
  durationS: 300,
  summary: '',
  path: const [],
  cameras: 0,
  bumps: 0,
  pointIds: const [],
  steps: steps,
);

/// Encodes a path as a Google polyline (precision 6).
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

// East 1 km on Zakho Road, then left (north) 1.2 km on Doman Street.
const _start = (36.8669, 42.9885);
final _corner = destinationPoint(_start.$1, _start.$2, 90, 1000);
final _end = destinationPoint(_corner.$1, _corner.$2, 0, 1200);

Map<String, dynamic> _stepJson(RouteStep s) => {
  'instruction': s.instruction,
  'type': s.type,
  'modifier': s.modifier,
  'name': s.name,
  'distanceM': s.distanceM,
  'durationS': s.durationS,
  'lat': s.lat,
  'lng': s.lng,
};

Future<AppController> _driving(WidgetTester tester) async {
  final app = AppController(
    storage: _MemoryStorage(),
    voice: _SilentVoice(),
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'routes': [
              {
                'distanceM': 2200,
                'durationS': 220,
                'summary': 'Zakho Road',
                'polyline': _encode([_start, _corner, _end]),
                'cameras': 0,
                'bumps': 0,
                'pointIds': const [],
                'steps': [
                  for (final s in [
                    _step('depart', '', 1000, 'Zakho Road'),
                    _step('turn', 'left', 1200, 'Doman Street'),
                    _step('arrive', '', 0),
                  ])
                    _stepJson(s),
                ],
              },
            ],
            'points': const [],
          }),
          200,
        ),
      ),
    ),
  );
  app.debugGpsFix(_at(_start));
  await tester.runAsync(
    () => app.planRoute(
      Place(
        id: 'pin:1',
        name: 'Mazi Mall',
        address: '',
        lat: _end.$1,
        lng: _end.$2,
        kind: 'mall',
      ),
    ),
  );
  app.startRoute();
  return app;
}

DriveSample _at((double, double) p, {double kmh = 40, DateTime? time}) =>
    DriveSample(
      lat: p.$1,
      lng: p.$2,
      speedMps: kmh / 3.6,
      heading: 90,
      time: time ?? DateTime.now(),
    );

Widget _banner(
  AppController app, {
  VoidCallback? onEnd,
  VoidCallback? onReroute,
}) => MaterialApp(
  theme: buildAppTheme(Brightness.dark),
  home: Scaffold(
    body: ListenableBuilder(
      listenable: app,
      builder: (_, _) => NavBanner(
        app: app,
        onEnd: onEnd ?? () {},
        onReroute: onReroute ?? () {},
      ),
    ),
  ),
);

void main() {
  group('the next turn', () {
    final route = _route([
      _step('depart', '', 1000, 'Zakho Road'),
      _step('turn', 'left', 1200, 'Doman Street'),
      _step('arrive', '', 0),
    ]);

    test('the first step still ahead, and how far', () {
      final at2200 = nextTurn(route, 2200)!;
      expect((at2200.step.modifier, at2200.inM), ('left', 1000));
      final at1500 = nextTurn(route, 1500)!;
      expect((at1500.step.name, at1500.inM), ('Doman Street', 300));
      // Past the turn: arriving is next.
      final at1100 = nextTurn(route, 1100)!;
      expect((at1100.step.type, at1100.inM), ('arrive', 1100));
      expect(nextTurn(route, 0)!.step.type, 'arrive');
      expect(nextTurn(route, 0)!.inM, 0);
      expect(at1500.then, isNull);
    });

    test('a turn right after the next one comes with it ("Then")', () {
      final quick = _route([
        _step('depart', '', 500, 'A'),
        _step('turn', 'right', 100, 'B'),
        _step('turn', 'left', 800, 'C'),
        _step('arrive', '', 0),
      ]);
      final next = nextTurn(quick, 1200)!;
      expect(next.step.name, 'B');
      expect(next.then?.name, 'C');
    });

    test('no turn-by-turn steps: none', () {
      expect(nextTurn(_route(const []), 500), isNull);
      expect(nextTurn(_route([_step('depart', '', 500)]), 500), isNull);
    });

    test('distances to a turn, as a driver reads them', () {
      expect(formatTurnDistance(37), '40 m');
      expect(formatTurnDistance(120), '100 m');
      expect(formatTurnDistance(349), '350 m');
      expect(formatTurnDistance(980), '1.0 km');
      expect(formatTurnDistance(1234), '1.2 km');
      expect(formatTurnDistance(12500), '13 km');
    });

    test('an arrow for each kind of step', () {
      expect(stepIcon(_step('turn', 'left', 0)), Icons.turn_left_rounded);
      expect(
        stepIcon(_step('turn', 'slight right', 0)),
        Icons.turn_slight_right_rounded,
      );
      expect(stepIcon(_step('roundabout', 'left', 0)), Icons.roundabout_left);
      expect(stepIcon(_step('fork', 'right', 0)), Icons.fork_right_rounded);
      expect(stepIcon(_step('arrive', '', 0)), Icons.sports_score_rounded);
    });
  });

  testWidgets('banner: the next turn, then the trip and End', (tester) async {
    final app = await _driving(tester);
    app.debugGpsFix(_at(destinationPoint(_start.$1, _start.$2, 90, 300)));
    var ended = false;
    await tester.pumpWidget(_banner(app, onEnd: () => ended = true));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.turn_left_rounded), findsOneWidget);
    expect(find.text('700 m'), findsOneWidget);
    expect(find.text('Turn left onto Doman Street'), findsOneWidget);
    // About 1.9 km of 2.2 km left: 190 s of 220.
    expect(find.text('3 min'), findsOneWidget);
    expect(find.textContaining('1.9 km · arrive '), findsOneWidget);
    expect(find.textContaining('Mazi Mall'), findsOneWidget);
    expect(find.text('New route'), findsNothing);

    // Past the turn: arriving is next.
    app.debugGpsFix(_at(destinationPoint(_corner.$1, _corner.$2, 0, 900)));
    await tester.pump();
    expect(find.text('300 m'), findsOneWidget);
    expect(find.text('Arrive at Mazi Mall'), findsOneWidget);
    expect(find.byIcon(Icons.sports_score_rounded), findsOneWidget);

    await tester.tap(find.byTooltip('End route'));
    expect(ended, isTrue);
  });

  testWidgets('banner: off the route, it says so and offers a new route', (
    tester,
  ) async {
    final app = await _driving(tester);
    // 300 m south of the road, for longer than it takes to count as off
    // the route (slowly, so no new route is looked for by itself).
    final off = destinationPoint(_start.$1, _start.$2, 180, 300);
    final t0 = DateTime.now();
    app.debugGpsFix(_at(off, kmh: 5, time: t0));
    app.debugGpsFix(
      _at(off, kmh: 5, time: t0.add(AppController.offRouteAfter * 1.5)),
    );
    expect(app.offRoute, isTrue);
    var rerouted = false;
    await tester.pumpWidget(_banner(app, onReroute: () => rerouted = true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Off the route'), findsOneWidget);
    expect(find.text('Go back to it, or get a new route'), findsOneWidget);
    await tester.tap(find.text('New route'));
    expect(rerouted, isTrue);
  });
}
