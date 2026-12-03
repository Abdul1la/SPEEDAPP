import '../utils/geo.dart';
import 'route_plan.dart';

/// A city the search screen suggests before anything is typed (and finds
/// by name when the server's search can't be reached).
class _City {
  const _City(
    this.name,
    this.lat,
    this.lng, {
    this.town = false,
    this.main = false,
    this.names = const [],
  });
  final String name;
  final double lat;
  final double lng;
  final bool town;

  /// One of Iraq's main cities: suggested even when far away.
  final bool main;

  /// Other spellings people type: English, Arabic and Kurdish.
  final List<String> names;
}

/// Cities and towns around Duhok, and Iraq's main cities. Coordinates are
/// the city points in OpenStreetMap (checked 2026-12), so a route goes to
/// the same spot as searching the name.
const _cities = [
  _City(
    'Duhok',
    36.8543,
    42.9925,
    main: true,
    names: ['Dohuk', 'Dahuk', 'Dihok', 'دهوك', 'دهۆک'],
  ),
  _City('Zakho', 37.1434, 42.6823, town: true, names: ['Zaxo', 'زاخو', 'زاخۆ']),
  _City(
    'Semel',
    36.8569,
    42.8473,
    town: true,
    names: ['Sumel', 'Simele', 'Sumail', 'سميل', 'سێمێل'],
  ),
  _City(
    'Amedi',
    37.0920,
    43.4874,
    town: true,
    names: ['Amadiya', 'Amadiyah', 'Amêdî', 'العمادية', 'ئامێدی'],
  ),
  _City(
    'Akre',
    36.7305,
    43.8749,
    town: true,
    names: ['Aqrah', 'Akrê', 'عقرة', 'ئاکرێ'],
  ),
  _City(
    'Bardarash',
    36.5027,
    43.5889,
    town: true,
    names: ['بردرش', 'بەردەڕەش'],
  ),
  _City(
    'Shekhan',
    36.6884,
    43.3458,
    town: true,
    names: ['Sheikhan', 'Shaykhan', 'الشيخان', 'شێخان'],
  ),
  _City(
    'Soran',
    36.6555,
    44.5422,
    town: true,
    names: ['Diana', 'سوران', 'سۆران'],
  ),
  _City(
    'Mosul',
    36.3416,
    43.1291,
    main: true,
    names: ['Mawsil', 'الموصل', 'مووسڵ'],
  ),
  _City(
    'Erbil',
    36.1912,
    44.0094,
    main: true,
    names: ['Arbil', 'Irbil', 'Hawler', 'Hewlêr', 'أربيل', 'هەولێر'],
  ),
  _City(
    'Kirkuk',
    35.4719,
    44.3954,
    main: true,
    names: ['Karkuk', 'كركوك', 'کەرکووک'],
  ),
  _City(
    'Sulaymaniyah',
    35.5571,
    45.4426,
    main: true,
    names: [
      'Sulaimani',
      'Sulaymaniya',
      'Suleimaniyah',
      'Slemani',
      'Silemani',
      'السليمانية',
      'سلێمانی',
    ],
  ),
  _City('Baghdad', 33.3062, 44.3872, main: true, names: ['بغداد', 'بەغدا']),
  _City(
    'Karbala',
    32.5958,
    44.0333,
    main: true,
    names: ['Kerbala', 'كربلاء', 'کەربەلا'],
  ),
  _City('Najaf', 32.0010, 44.3300, main: true, names: ['النجف', 'نەجەف']),
  _City(
    'Basra',
    30.4952,
    47.8091,
    main: true,
    names: ['Basrah', 'البصرة', 'بەسرە'],
  ),
];

/// Closer than this, you are already there: not suggested.
const _hereM = 5000.0;

/// What to suggest from [lat], [lng]: the nearest cities and towns (within
/// 150 km), and Iraq's main cities further away. Each list nearest first.
({List<Place> nearby, List<Place> main}) suggestedCities(
  double lat,
  double lng, {
  int nearbyCount = 5,
}) {
  final byDistance = [
    for (final c in _cities)
      (city: c, m: distanceMeters(lat, lng, c.lat, c.lng)),
  ]..sort((a, b) => a.m.compareTo(b.m));
  final away = byDistance.where((e) => e.m > _hereM);
  final nearby = away.where((e) => e.m <= 150000).take(nearbyCount).toList();
  final main = away.where((e) => e.city.main && !nearby.contains(e));
  return (
    nearby: [for (final e in nearby) _place(e.city)],
    main: [for (final e in main) _place(e.city)],
  );
}

/// The cities and towns above whose name, in any spelling, starts like
/// [query] ("zak", "Hawler", "زاخۆ", "اربيل"...), nearest to [lat], [lng]
/// first. For when the server's search can't be reached: these places
/// are known without it.
List<Place> citiesMatching(String query, double lat, double lng) {
  final q = simplifyName(query);
  if (q.length < 2) return const [];
  bool matches(_City c) => [c.name, ...c.names].any((n) {
    final name = simplifyName(n);
    return name.startsWith(q) || name.split(' ').any((w) => w.startsWith(q));
  });
  final found = [
    for (final c in _cities)
      if (matches(c)) (city: c, m: distanceMeters(lat, lng, c.lat, c.lng)),
  ]..sort((a, b) => a.m.compareTo(b.m));
  return [for (final e in found) _place(e.city)];
}

Place _place(_City c) => Place(
  id: 'city:${c.name.toLowerCase()}',
  name: c.name,
  address: '',
  lat: c.lat,
  lng: c.lng,
  kind: c.town ? 'town' : 'city',
);

/// A name in one spelling, so different ways of typing it match:
/// lowercase, no accents (ê -> e), no Arabic vowel marks, one form for
/// letters Arabic and Kurdish write several ways (أ/إ/آ, ة/ە/ه, ى/ي/ی,
/// ك/ک...), and without a leading "ال" or "al-". The server simplifies
/// searches the same way (normalizeQuery in backend/src/services/geo.ts).
String simplifyName(String text) {
  const latin = {'ê': 'e', 'î': 'i', 'û': 'u', 'ç': 'c', 'ş': 's'};
  var s = text.toLowerCase().trim();
  for (final MapEntry(:key, :value) in latin.entries) {
    s = s.replaceAll(key, value);
  }
  s = s
      .replaceAll(RegExp(r'[\u064B-\u0652\u0670\u0640]'), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll(RegExp('[ةەھ]'), 'ه')
      .replaceAll(RegExp('[ىيی]'), 'ي')
      .replaceAll('ک', 'ك')
      .replaceAll('ۆ', 'و')
      .replaceAll(RegExp('[ێې]'), 'ي')
      .replaceAll('ڵ', 'ل')
      .replaceAll('ڕ', 'ر')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
  return s.replaceFirst(RegExp(r'^(ال|al )'), '');
}
