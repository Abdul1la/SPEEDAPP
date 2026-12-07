import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/route_plan.dart';
import 'package:new_project/models/route_rank.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/api_client.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/widgets/spot_actions.dart';

class _MemoryStorage extends Storage {
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
  @override
  Future<List<Place>> loadRecentPlaces() async => [];
  @override
  Future<void> saveRecentPlaces(List<Place> places) async {}
}

AppController _appWith(http.Client client) => AppController(
  storage: _MemoryStorage(),
  api: ApiClient(baseUrl: 'http://test', client: client),
);

RouteStep _step(String type, [String modifier = '']) => RouteStep(
  instruction: '$type $modifier',
  type: type,
  modifier: modifier,
  name: '',
  distanceM: 100,
  durationS: 10,
  lat: 36.86,
  lng: 42.98,
);

/// A way with [turns] left turns between leaving and arriving.
RouteOption _way(
  String name, {
  required int minutes,
  required double km,
  int? turns,
  int bumps = 0,
}) => RouteOption(
  distanceM: (km * 1000).round(),
  durationS: minutes * 60,
  summary: name,
  path: const [],
  cameras: 0,
  bumps: bumps,
  pointIds: const [],
  steps: turns == null
      ? const []
      : [
          _step('depart'),
          for (var i = 0; i < turns; i++) _step('turn', 'left'),
          _step('arrive'),
        ],
);

Map<String, dynamic> _json(RouteOption r) => {
  'distanceM': r.distanceM,
  'durationS': r.durationS,
  'summary': r.summary,
  'polyline': '',
  'cameras': r.cameras,
  'bumps': r.bumps,
  'pointIds': const <String>[],
  'steps': [
    for (final s in r.steps)
      {
        'instruction': s.instruction,
        'type': s.type,
        'modifier': s.modifier,
        'name': s.name,
        'distanceM': s.distanceM,
        'durationS': s.durationS,
        'lat': s.lat,
        'lng': s.lng,
      },
  ],
};

void main() {
  group('easy, fast and near: which way comes first', () {
    test('turns are the steps where the driver has to do something', () {
      final steps = [
        _step('depart'),
        _step('turn', 'left'), // 1
        _step('continue', 'straight'),
        _step('new name', 'straight'),
        _step('roundabout', 'straight'), // 2: still a roundabout
        _step('fork', 'slight right'), // 3
        _step('continue', 'left'), // 4: the road turns
        _step('continue', 'slight left'), // just a bend
        _step('merge', 'slight left'),
        _step('turn', 'straight'), // straight on at a crossing
        _step('end of road', 'right'), // 5
        _step('off ramp', 'slight right'), // 6
        _step('arrive'),
      ];
      expect(countTurns(steps), 6);
    });

    test('a bit slower but much easier and shorter comes first', () {
      final fastest = _way('Center', minutes: 20, km: 18, turns: 14, bumps: 2);
      final easy = _way('Ring Road', minutes: 21, km: 15, turns: 4);
      final slow = _way('Old Road', minutes: 35, km: 12, turns: 2);
      final ranked = rankRoutes([fastest, easy, slow]);
      expect(ranked.map((r) => r.summary), ['Ring Road', 'Center', 'Old Road']);
      expect(routeTags(ranked, 0), isEmpty);
      expect(routeTags(ranked, 1), {RouteTag.fastest});
      expect(routeTags(ranked, 2), {RouteTag.shortest, RouteTag.easiest});
    });

    test('never a long detour first, however easy', () {
      // 25 min against 20: more than 3 minutes (and a tenth) slower.
      final fastest = _way('Center', minutes: 20, km: 30, turns: 40);
      final detour = _way('Detour', minutes: 25, km: 10, turns: 0);
      expect(rankRoutes([fastest, detour]).first.summary, 'Center');
      expect(slowestBestS(20 * 60), 20 * 60 + 180);
      expect(slowestBestS(2 * 3600), 2 * 3600 + 720);
    });

    test('the same in every way: the routing service order is kept', () {
      final a = _way('A', minutes: 10, km: 8, turns: 3);
      final b = _way('B', minutes: 10, km: 8, turns: 3);
      expect(rankRoutes([a, b]), [a, b]);
      expect(rankRoutes([b, a]), [b, a]);
      expect(routeTags([a, b], 0), isEmpty, reason: 'nothing stands out');
      expect(rankRoutes([a]), [a]);
      expect(routeTags([a], 0), isEmpty);
    });

    test('bumps on the way count against it', () {
      // A minute slower is worth it to skip 8 bumps.
      final bumpy = _way('Bumpy', minutes: 10, km: 8, turns: 3, bumps: 8);
      final smooth = _way('Smooth', minutes: 11, km: 8, turns: 3);
      expect(rankRoutes([bumpy, smooth]).first.summary, 'Smooth');
    });

    test('a way without turn-by-turn steps: turns are not compared', () {
      final many = _way('Many turns', minutes: 10, km: 8, turns: 12);
      final unknown = _way('Unknown', minutes: 11, km: 8);
      // With turns compared, "Unknown" (0 known turns) would win.
      expect(rankRoutes([many, unknown]).first.summary, 'Many turns');
      expect(routeTags([many, unknown], 1), isEmpty);
      expect(turnsLabel(0), 'No turns');
      expect(turnsLabel(1), '1 turn');
      expect(turnsLabel(7), '7 turns');
    });

    test('the app puts the best way first when it gets the routes', () async {
      final fastest = _way('Center', minutes: 20, km: 18, turns: 14, bumps: 2);
      final easy = _way('Ring Road', minutes: 21, km: 15, turns: 4);
      final app = _appWith(
        MockClient((request) async {
          if (request.url.path != '/v1/routes') {
            return http.Response('{}', 404);
          }
          return http.Response(
            jsonEncode({
              'routes': [_json(fastest), _json(easy)],
              'points': const [],
            }),
            200,
          );
        }),
      );
      app.debugGpsFix(
        DriveSample(
          lat: 36.86,
          lng: 42.98,
          speedMps: 0,
          heading: 0,
          time: DateTime.now(),
        ),
      );
      await app.planRoute(
        const Place(id: 'R1', name: 'Zakho', address: '', lat: 37.1, lng: 42.7),
      );
      expect(app.routeOptions.map((r) => r.summary), ['Ring Road', 'Center']);
      expect(app.selectedRoute, 0);
      expect(app.route!.summary, 'Ring Road');
    });
  });

  group('a spot tapped on the map', () {
    test('named after what the server says is there', () async {
      Uri? asked;
      final app = _appWith(
        MockClient((request) async {
          asked = request.url;
          return http.Response(
            jsonEncode({
              'place': {
                'id': 'N9',
                'name': 'Mazi Mall',
                'address': 'Duhok, Iraq',
                'lat': 36.8601,
                'lng': 42.9802,
                'kind': 'mall',
              },
            }),
            200,
          );
        }),
      );
      final place = await app.placeAt(36.86, 42.98);
      expect(asked!.path, '/v1/places/at');
      expect(asked!.queryParameters, {'lat': '36.860000', 'lng': '42.980000'});
      expect(
        (place.name, place.address, place.kind),
        ('Mazi Mall', 'Duhok, Iraq', 'mall'),
      );
      // Directions go to the spot tapped, not to where the mall's pin is.
      expect((place.lat, place.lng), (36.86, 42.98));
    });

    test('nothing named there: a dropped pin, with what it is near', () async {
      final app = _appWith(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'place': {
                'id': 'X1',
                'name': '',
                'address': 'Near Mazi Mall',
                'lat': 36.86,
                'lng': 42.98,
                'kind': 'pin',
              },
            }),
            200,
          ),
        ),
      );
      final place = await app.placeAt(36.86, 42.98);
      expect(
        (place.name, place.address, place.kind),
        (AppController.droppedPinName, 'Near Mazi Mall', 'pin'),
      );
    });

    test(
      'no internet, an older server, or nothing known: a plain pin',
      () async {
        for (final client in [
          MockClient((_) async => throw const SocketException('offline')),
          MockClient((_) async => http.Response('{}', 404)),
          MockClient((_) async => http.Response('{"place":null}', 200)),
        ]) {
          final place = await _appWith(client).placeAt(36.86, 42.98);
          expect(place.name, AppController.droppedPinName);
          expect(place.address, '');
          expect(place.kind, 'pin');
          expect((place.lat, place.lng), (36.86, 42.98));
        }
      },
    );

    testWidgets('menu: go here, add a camera or a bump', (tester) async {
      final app = _appWith(MockClient((_) async => http.Response('{}', 404)));
      final named = Completer<Place>();
      SpotAction? picked;
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    picked = await showSpotActions(
                      context,
                      app,
                      lat: 36.86,
                      lng: 42.98,
                      place: named.future,
                    );
                    closed = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> open() async {
        closed = false;
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(tester.takeException(), isNull);
      // While the name is looked up.
      expect(find.text(AppController.droppedPinName), findsOneWidget);
      expect(find.text('Finding what is here…'), findsOneWidget);
      expect(find.text('Go here'), findsOneWidget);
      expect(find.text('Add camera'), findsOneWidget);
      expect(find.text('Add bump'), findsOneWidget);

      named.complete(
        const Place(
          id: 'pin:1',
          name: 'Mazi Mall',
          address: 'Duhok, Iraq',
          lat: 36.86,
          lng: 42.98,
          kind: 'mall',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mazi Mall'), findsOneWidget);
      expect(find.text('Mall · Duhok, Iraq'), findsOneWidget);

      await tester.tap(find.text('Go here'));
      await tester.pumpAndSettle();
      expect((closed, picked), (true, SpotAction.goHere));

      await open();
      await tester.tap(find.text('Add camera'));
      await tester.pumpAndSettle();
      expect(picked, SpotAction.addCamera);

      await open();
      await tester.tap(find.text('Add bump'));
      await tester.pumpAndSettle();
      expect(picked, SpotAction.addBump);

      await open();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect((closed, picked), (true, null));
    });
  });
}
