import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/route_plan.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/models/suggested_cities.dart';
import 'package:new_project/screens/search_screen.dart';
import 'package:new_project/services/api_client.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/utils/geo.dart';

class _MemoryStorage extends Storage {
  List<Place> recent = [];
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
  @override
  Future<List<Place>> loadRecentPlaces() async => recent;
  @override
  Future<void> saveRecentPlaces(List<Place> places) async => recent = places;
}

/// The server as on the day search broke: up, but its search service
/// (Photon) refuses it, so every search is a 502 "geo_unavailable".
http.Client _searchDown() => MockClient((request) async {
  if (request.url.path == '/v1/places') {
    return http.Response(
      jsonEncode({
        'error': {
          'code': 'geo_unavailable',
          'message':
              'Search and directions are not available right now. Try again in a minute.',
        },
      }),
      502,
      headers: {'content-type': 'application/json'},
    );
  }
  return http.Response('{}', 404);
});

/// No internet at all.
http.Client _offline() =>
    MockClient((request) async => throw http.ClientException('offline'));

Future<Place?> Function() _openSearch(WidgetTester tester, http.Client server) {
  final app = AppController(
    storage: _MemoryStorage(),
    api: ApiClient(baseUrl: 'http://test', client: server),
  );
  Place? picked;
  return () async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  picked = (await Navigator.push<PlaceChoice>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          SearchScreen(app: app, storage: _MemoryStorage()),
                    ),
                  ))?.place,
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return picked;
  };
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump(const Duration(milliseconds: 400)); // debounce
  await tester.pumpAndSettle();
}

void main() {
  group('cities the app knows, by any spelling', () {
    List<String> find(String q) => [
      for (final p in citiesMatching(q, homeLat, homeLng)) p.name,
    ];

    test('English, Arabic and Kurdish names', () {
      expect(find('zakho'), ['Zakho']);
      expect(find('Zak'), ['Zakho']);
      expect(find('زاخو'), ['Zakho']); // Arabic
      expect(find('زاخۆ'), ['Zakho']); // Kurdish
      expect(find('hawler'), ['Erbil']);
      expect(find('Hewler'), ['Erbil']); // without the ê
      expect(find('اربيل'), ['Erbil']); // without the hamza
      expect(find('هەولێر'), ['Erbil']);
      expect(find('الموصل'), ['Mosul']);
      expect(find('موصل'), ['Mosul']); // without "ال"
      expect(find('slemani'), ['Sulaymaniyah']);
      expect(find('دهۆک'), ['Duhok']);
    });

    test('nearest first; nothing for one letter or unknown names', () {
      expect(find('ba'), ['Bardarash', 'Baghdad', 'Basra']);
      expect(find('z'), isEmpty);
      expect(find('pizza'), isEmpty);
      final zakho = citiesMatching('zakho', homeLat, homeLng).single;
      expect(zakho.located, isTrue);
      expect(zakho.kind, 'town');
    });
  });

  testWidgets('search service down: "zakho" still finds Zakho', (tester) async {
    final open = _openSearch(tester, _searchDown());
    await open();
    await _type(tester, 'zakho');
    expect(find.textContaining('Search isn\'t working right now'), findsOne);
    expect(find.text('Zakho'), findsOneWidget);
    // Not the server's "not available" message alone any more.
    expect(find.textContaining('Try again in a minute'), findsNothing);
  });

  testWidgets('picked from the app\'s cities: a place to drive to', (
    tester,
  ) async {
    final app = AppController(
      storage: _MemoryStorage(),
      api: ApiClient(baseUrl: 'http://test', client: _searchDown()),
    );
    PlaceChoice? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => picked = await Navigator.push<PlaceChoice>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      SearchScreen(app: app, storage: _MemoryStorage()),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _type(tester, 'زاخۆ');
    }

    // The place itself: first the routes there.
    await open();
    await tester.tap(find.text('Zakho'));
    await tester.pumpAndSettle();
    expect(picked?.place.name, 'Zakho');
    expect(picked!.place.lat, closeTo(37.1434, 0.001));
    expect(picked!.place.lng, closeTo(42.6823, 0.001));
    expect(picked!.go, isFalse);

    // Its Go button: drive there right away.
    final semantics = tester.ensureSemantics();
    await open();
    await tester.tap(find.bySemanticsLabel('Go to Zakho'));
    await tester.pumpAndSettle();
    expect(picked?.place.name, 'Zakho');
    expect(picked!.go, isTrue);
    semantics.dispose();
  });

  testWidgets('no internet: the known cities, said why', (tester) async {
    await _openSearch(tester, _offline())();
    await _type(tester, 'erbil');
    expect(find.text('No internet. Cities and towns the app knows:'), findsOne);
    expect(find.text('Erbil'), findsOneWidget);
  });

  testWidgets('a place the app doesn\'t know: the server\'s message', (
    tester,
  ) async {
    await _openSearch(tester, _searchDown())();
    await _type(tester, 'pizza');
    expect(find.textContaining('Try again in a minute'), findsOneWidget);
  });
}
