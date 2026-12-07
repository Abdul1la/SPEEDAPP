import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models/route_plan.dart';
import '../models/suggested_cities.dart';
import '../services/api_client.dart';
import '../services/storage.dart';
import '../theme/app_theme.dart';
import '../utils/geo.dart';
import '../utils/layout.dart';
import '../widgets/ui.dart';

/// A place picked in search. [go]: its Go button (start the best route
/// right away) rather than the place itself (first show the routes).
typedef PlaceChoice = ({Place place, bool go});

/// Opens place search. Returns the chosen place, or null.
Future<PlaceChoice?> showPlaceSearch(BuildContext context, AppController app) =>
    Navigator.push<PlaceChoice>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SearchScreen(app: app),
      ),
    );

/// A picture for a kind of place, and the color of the soft square behind
/// it. The pictures are Microsoft's Fluent Emoji (MIT License, see
/// assets/images/CREDITS.md).
typedef PlaceArt = ({String image, Color tint});

const _fuel = (image: 'assets/images/places/fuel.png', tint: Color(0xFFFF3B30));
const _food = (
  image: 'assets/images/places/restaurant.png',
  tint: Color(0xFFFF9500),
);
const _cafe = (image: 'assets/images/places/cafe.png', tint: Color(0xFFA2845E));
const _hospital = (
  image: 'assets/images/places/hospital.png',
  tint: Color(0xFFFF2D55),
);
const _pharmacy = (
  image: 'assets/images/places/pharmacy.png',
  tint: Color(0xFF30B0C7),
);
const _hotel = (
  image: 'assets/images/places/hotel.png',
  tint: Color(0xFF5856D6),
);
const _mall = (image: 'assets/images/places/mall.png', tint: Color(0xFFFFCC00));
const _market = (
  image: 'assets/images/places/supermarket.png',
  tint: Color(0xFF34C759),
);

/// The picture for a kind of place, if it has one (fuel, restaurant...).
PlaceArt? placeArt(String kind) => switch (kind) {
  'fuel' => _fuel,
  'restaurant' || 'fast_food' || 'food_court' => _food,
  'cafe' => _cafe,
  'hospital' || 'clinic' => _hospital,
  'pharmacy' => _pharmacy,
  'hotel' || 'motel' || 'guest_house' => _hotel,
  'mall' || 'department_store' => _mall,
  'supermarket' || 'convenience' => _market,
  _ => null,
};

typedef _Kind = ({String label, String word, PlaceArt art});

/// Buttons for kinds of places: each searches the nearest ones. The words
/// are ones the server knows (PLACE_KINDS in backend/src/services/geo.ts).
const List<_Kind> _kinds = [
  (label: 'Fuel', word: 'fuel', art: _fuel),
  (label: 'Restaurants', word: 'restaurant', art: _food),
  (label: 'Cafés', word: 'cafe', art: _cafe),
  (label: 'Hospitals', word: 'hospital', art: _hospital),
  (label: 'Pharmacies', word: 'pharmacy', art: _pharmacy),
  (label: 'Hotels', word: 'hotel', art: _hotel),
  (label: 'Malls', word: 'mall', art: _mall),
  (label: 'Supermarkets', word: 'supermarket', art: _market),
];

/// Search as you type ("Duhok", a street, a shop...). Before typing: kinds
/// of places to find nearby, recent places, and cities near and far.
/// Places in Iraq only (cities first; "cafe", "مطعم"... lists the nearest).
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.app, this.storage});

  final AppController app;

  /// Where recent searches are kept (tests pass a memory one).
  final Storage? storage;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _maxRecent = 8;
  static const _debounce = Duration(milliseconds: 250);

  final _query = TextEditingController();
  final _focus = FocusNode();

  /// This screen's own snack bars: they go away with it.
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// The kind buttons above the results, to scroll the chosen one into view.
  final _chipKeys = {for (final k in _kinds) k.word: GlobalKey()};

  late final Storage _storage = widget.storage ?? Storage();
  List<Place> _recent = [];
  List<Place> _results = [];
  bool _loading = false;
  String? _error;
  Timer? _timer;
  int _request = 0;
  bool _precached = false;

  /// Results already found while typing: shown again at once (typing back).
  final Map<String, List<Place>> _cache = {};

  /// The place being looked up after a tap (Google results), if any.
  String? _resolving;

  /// One id for this whole search (Google bills it as one search).
  final String _session = base64Url
      .encode(List.generate(24, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');

  @override
  void initState() {
    super.initState();
    _storage
        .loadRecentPlaces()
        .then((r) {
          if (mounted) setState(() => _recent = r);
        })
        .catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The kind pictures show at once, without popping in.
    if (!_precached) {
      _precached = true;
      for (final k in _kinds) {
        precacheImage(AssetImage(k.art.image), context).catchError((_) {});
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The kind of place being searched ("fuel" typed or tapped), if any.
  _Kind? get _kind {
    final q = _query.text.trim().toLowerCase();
    for (final k in _kinds) {
      if (k.word == q) return k;
    }
    return null;
  }

  void _onChanged(String text) {
    _timer?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      setState(() {
        _results = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    final cached = _cache[q.toLowerCase()];
    if (cached != null) {
      _request++; // a search still running is out of date
      setState(() {
        _results = cached;
        _loading = false;
        _error = cached.isEmpty ? 'Nothing found for "$q".' : null;
      });
      return;
    }
    setState(() => _loading = true);
    _timer = Timer(_debounce, () => _search(q));
  }

  Future<void> _search(String q) async {
    final id = ++_request;
    try {
      final found = await widget.app.searchPlaces(q, session: _session);
      _cache[q.toLowerCase()] = found;
      if (!mounted || id != _request) return; // a newer search is running
      setState(() {
        _results = found;
        _loading = false;
        _error = found.isEmpty ? 'Nothing found for "$q".' : null;
      });
    } on ApiException catch (e) {
      if (!mounted || id != _request) return;
      // The server can't search now (no internet, or its search service is
      // down): the cities and towns the app knows still show. Not kept in
      // the cache, so the next search asks the server again.
      final pos = widget.app.position;
      final known = citiesMatching(q, pos?.lat ?? homeLat, pos?.lng ?? homeLng);
      setState(() {
        _results = known;
        _loading = false;
        _error = known.isNotEmpty
            ? (e.offline
                  ? 'No internet. Cities and towns the app knows:'
                  : 'Search isn\'t working right now. Cities and towns the app knows:')
            : e.offline
            ? 'No internet connection. Search needs internet.'
            : e.message;
      });
    }
  }

  void _snack(SnackBar bar) {
    final m = _messenger.currentState;
    if (m == null) return;
    m.hideCurrentSnackBar();
    m.showSnackBar(bar);
  }

  /// [go]: the place's Go button (start the best route right away).
  Future<void> _pick(Place place, {bool go = false}) async {
    if (_resolving != null) return;
    var picked = place;
    if (!place.located) {
      setState(() => _resolving = place.id);
      try {
        picked = await widget.app.resolvePlace(place, session: _session);
      } on ApiException catch (e) {
        if (!mounted) return;
        setState(() => _resolving = null);
        _snack(
          SnackBar(
            content: Text(
              e.offline
                  ? 'No internet connection. Try again when online.'
                  : e.message,
            ),
          ),
        );
        return;
      }
    }
    final recent = [
      picked,
      ..._recent.where((r) => r.id != picked.id),
    ].take(_maxRecent).toList();
    unawaited(_storage.saveRecentPlaces(recent).catchError((_) {}));
    if (mounted) Navigator.pop<PlaceChoice>(context, (place: picked, go: go));
  }

  /// Clears the recent places, with a way to undo it.
  void _clearRecent() {
    final old = _recent;
    setState(() => _recent = []);
    unawaited(_storage.saveRecentPlaces([]).catchError((_) {}));
    _snack(
      SnackBar(
        content: const Text('Recent places cleared'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted) return;
            setState(() => _recent = old);
            unawaited(_storage.saveRecentPlaces(old).catchError((_) {}));
          },
        ),
      ),
    );
  }

  void _clearQuery() {
    _query.clear();
    _onChanged('');
    _focus.requestFocus();
  }

  /// A kind-of-place button: searches it ("fuel" lists the nearest). The
  /// keyboard goes away so the places can be seen. Tapping the kind being
  /// searched goes back to the start.
  void _searchKind(String word) {
    if (_kind?.word == word) {
      _clearQuery();
      return;
    }
    _focus.unfocus();
    _query.value = TextEditingValue(
      text: word,
      selection: TextSelection.collapsed(offset: word.length),
    );
    _onChanged(word);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _chipKeys[word]?.currentContext;
      if (chip == null || !chip.mounted) return;
      Scrollable.ensureVisible(
        chip,
        alignment: 0.5,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// A card of places, one per row.
  Widget _placeList(
    List<Place> places, {
    required bool recent,
    required ({double lat, double lng})? from,
  }) => AppCard(
    child: Column(
      children: [
        for (var i = 0; i < places.length; i++) ...[
          if (i > 0) const Divider(indent: _PlaceRow.textStart),
          _PlaceRow(
            place: places[i],
            recent: recent,
            busy: _resolving == places[i].id,
            from: from,
            onTap: () => _pick(places[i]),
            onGo: () => _pick(places[i], go: true),
          ),
        ],
      ],
    ),
  );

  Widget _searchBar(Palette p) {
    final r = BorderRadius.circular(Radii.md);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.md,
        Space.sm,
        Space.lg,
        Space.md,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.pop(context),
            style: IconButton.styleFrom(
              backgroundColor: p.surface,
              fixedSize: const Size.square(48),
            ),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: TextField(
              controller: _query,
              focusNode: _focus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (t) {
                _timer?.cancel();
                if (t.trim().length >= 2) _search(t.trim());
              },
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: p.text,
              ),
              decoration: InputDecoration(
                hintText: 'Search a place or address',
                hintStyle: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w400,
                  color: p.textTertiary,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                prefixIcon: Icon(Icons.search_rounded, color: p.textSecondary),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        onPressed: _clearQuery,
                        icon: Icon(
                          Icons.cancel_rounded,
                          size: 20,
                          color: p.textTertiary,
                        ),
                      ),
                border: OutlineInputBorder(
                  borderRadius: r,
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: r,
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: r,
                  borderSide: BorderSide(
                    color: p.primary.withValues(alpha: 0.7),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The kinds as a row of chips, while one is being searched: switch to
  /// another without going back.
  Widget _kindChips(_Kind selected) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
    child: Row(
      children: [
        for (final (i, k) in _kinds.indexed) ...[
          if (i > 0) const SizedBox(width: Space.sm),
          _KindChip(
            key: _chipKeys[k.word],
            kind: k,
            selected: k.word == selected.word,
            onTap: () => _searchKind(k.word),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final start = _query.text.trim().length < 2;
    final kind = start ? null : _kind;
    final pos = widget.app.position;
    final from = pos == null ? null : (lat: pos.lat, lng: pos.lng);
    // Cities near and far: from where I am, or from Duhok before GPS.
    final cities = start
        ? suggestedCities(pos?.lat ?? homeLat, pos?.lng ?? homeLng)
        : null;
    // Readable width on tablets: the bar and the list keep to the middle.
    final side = Layout.sideGutter(
      MediaQuery.sizeOf(context).width,
      min: Space.lg,
    );

    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              PageWidth(child: _searchBar(p)),
              if (kind != null) PageWidth(child: _kindChips(kind)),
              SizedBox(
                height: 2,
                child: _loading
                    ? const LinearProgressIndicator(
                        minHeight: 2,
                        backgroundColor: Colors.transparent,
                      )
                    : null,
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    side,
                    Space.xs,
                    side,
                    Space.xl + MediaQuery.paddingOf(context).bottom,
                  ),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    if (start) ...[
                      const _Header('Find nearby', top: 0),
                      _KindGrid(onTap: _searchKind),
                      if (_recent.isNotEmpty) ...[
                        _Header(
                          'Recent',
                          trailing: TextButton(
                            onPressed: _clearRecent,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.sm,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(
                                fontFamily: AppFonts.ui,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: const Text('Clear'),
                          ),
                        ),
                        _placeList(_recent, recent: true, from: from),
                      ],
                      if (cities != null && cities.nearby.isNotEmpty) ...[
                        const _Header('Nearby cities'),
                        _placeList(cities.nearby, recent: false, from: from),
                      ],
                      if (cities != null && cities.main.isNotEmpty) ...[
                        const _Header('Main cities'),
                        _placeList(cities.main, recent: false, from: from),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.md,
                          Space.xxl,
                          Space.md,
                          0,
                        ),
                        child: Text(
                          'Type a city, area, street, shop or mall, in English, Arabic or Kurdish. Places in Iraq only. Then pick the way to drive there; the app shows the speed cameras and bumps on each way.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: p.textTertiary,
                          ),
                        ),
                      ),
                    ] else ...[
                      if (_error != null)
                        _Hint(icon: Icons.search_off_rounded, text: _error!),
                      if (_results.isNotEmpty) ...[
                        _placeList(_results, recent: false, from: from),
                        _Credit(google: _results.any((p) => p.fromGoogle)),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Title above a group ("Recent"), with an optional button at its end.
class _Header extends StatelessWidget {
  const _Header(this.text, {this.top = Space.xxl, this.trailing});

  final String text;
  final double top;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(4, top, 0, Space.xs),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.textSecondary,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

/// A kind's picture on a soft square of its color.
class _ArtTile extends StatelessWidget {
  const _ArtTile({required this.art, required this.size});

  final PlaceArt art;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final image = size * 0.64;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: art.tint.withValues(alpha: dark ? 0.24 : 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      alignment: Alignment.center,
      child: Image.asset(
        art.image,
        width: image,
        height: image,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) =>
            Icon(Icons.place_rounded, size: size * 0.5, color: art.tint),
      ),
    );
  }
}

/// All the kinds of places, four to a row, in one card.
class _KindGrid extends StatelessWidget {
  const _KindGrid({required this.onTap});

  final ValueChanged<String> onTap;

  static const _perRow = 4;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.symmetric(
      horizontal: Space.xs,
      vertical: Space.md,
    ),
    child: Column(
      children: [
        for (var r = 0; r < _kinds.length; r += _perRow) ...[
          if (r > 0) const SizedBox(height: Space.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final k in _kinds.skip(r).take(_perRow))
                Expanded(
                  child: _KindTile(kind: k, onTap: () => onTap(k.word)),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

/// A kind of place in the grid: its picture, its name below. Shrinks a
/// little while pressed.
class _KindTile extends StatefulWidget {
  const _KindTile({required this.kind, required this.onTap});

  final _Kind kind;
  final VoidCallback onTap;

  @override
  State<_KindTile> createState() => _KindTileState();
}

class _KindTileState extends State<_KindTile> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    return Semantics(
      button: true,
      label: k.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: widget.onTap,
        onHighlightChanged: (v) => setState(() => _down = v),
        borderRadius: BorderRadius.circular(Radii.md),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        child: AnimatedScale(
          scale: _down ? 0.92 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 2,
              vertical: Space.xs,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ArtTile(art: k.art, size: 56),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    k.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.1,
                      color: context.palette.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A kind of place as a chip, above the places found.
class _KindChip extends StatelessWidget {
  const _KindChip({
    super.key,
    required this.kind,
    required this.selected,
    required this.onTap,
  });

  final _Kind kind;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? p.primary : p.surface,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 14, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  kind.art.image,
                  width: 20,
                  height: 20,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) =>
                      const SizedBox.square(dimension: 20),
                ),
                const SizedBox(width: 6),
                Text(
                  kind.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? p.onPrimary : p.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({
    required this.place,
    required this.recent,
    required this.onTap,
    this.onGo,
    this.busy = false,
    this.from,
  });

  static const _tile = 40.0;

  /// Where the name starts: the dividers line up with it.
  static const textStart = Space.lg + _tile + Space.md;

  final Place place;
  final bool recent;
  final VoidCallback onTap;

  /// Go: start the best route there right away.
  final VoidCallback? onGo;

  /// Looking up where it is (shows a spinner).
  final bool busy;
  final ({double lat, double lng})? from;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final f = from;
    final meters =
        place.distanceM ??
        (f == null || !place.located
            ? null
            : distanceMeters(f.lat, f.lng, place.lat, place.lng));
    final km = meters == null ? null : meters / 1000;
    final distance = km == null
        ? null
        : (km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km');
    final art = recent ? null : placeArt(place.kind);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        child: Row(
          children: [
            if (art != null)
              _ArtTile(art: art, size: _tile)
            else
              IconTile(
                color: recent ? p.textSecondary : p.primary,
                soft: true,
                size: _tile,
                icon: recent ? Icons.history_rounded : placeIcon(place.kind),
              ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: p.text,
                    ),
                  ),
                  if (details(place).isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      details(place),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: p.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
            if (busy) ...[
              const SizedBox(width: Space.sm),
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ] else if (distance != null) ...[
              const SizedBox(width: Space.sm),
              Text(
                distance,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: p.textTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (onGo case final go? when !busy) ...[
              const SizedBox(width: Space.md),
              Semantics(
                // Its own button for screen readers, not part of the row.
                container: true,
                button: true,
                label: 'Go to ${place.name}',
                excludeSemantics: true,
                child: FilledButton.icon(
                  onPressed: go,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 40),
                    padding: const EdgeInsets.symmetric(horizontal: Space.md),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.navigation_rounded, size: 18),
                  label: const Text('Go'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Where the results come from (the services' terms ask for this).
class _Credit extends StatelessWidget {
  const _Credit({required this.google});
  final bool google;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, right: Space.xs),
      child: Text(
        google ? 'Google Maps' : '© OpenStreetMap contributors',
        textAlign: TextAlign.end,
        style: TextStyle(
          fontSize: 12,
          fontWeight: google ? FontWeight.w500 : FontWeight.w400,
          color: p.textTertiary,
        ),
      ),
    );
  }
}

/// Nothing to show (nothing found, no internet): an icon and why.
class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: Space.xxl * 2,
        horizontal: Space.xl,
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: p.fill, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: 30, color: p.textSecondary),
          ),
          const SizedBox(height: Space.lg),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              height: 1.35,
              color: p.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Restaurant · Bahdinan Quarter, Duhok": what it is, then where.
String details(Place place) => [
  placeKindLabel(place.kind),
  if (place.address.isNotEmpty) place.address,
].join(' · ');

/// An icon for a kind of place (city, road, mall, fuel station...).
IconData placeIcon(String kind) => switch (kind) {
  'pin' => Icons.push_pin_rounded,
  'city' ||
  'town' ||
  'village' ||
  'hamlet' ||
  'state' ||
  'county' => Icons.location_city_rounded,
  'suburb' ||
  'neighbourhood' ||
  'quarter' ||
  'residential' ||
  'apartments' => Icons.holiday_village_rounded,
  'motorway' ||
  'trunk' ||
  'primary' ||
  'secondary' ||
  'tertiary' ||
  'road' ||
  'street' => Icons.route_rounded,
  'address' || 'house' || 'building' => Icons.home_rounded,
  'mall' => Icons.local_mall_rounded,
  'supermarket' || 'convenience' => Icons.shopping_cart_rounded,
  'shop' || 'clothes' || 'electronics' => Icons.storefront_rounded,
  'bakery' => Icons.bakery_dining_rounded,
  'restaurant' || 'fast_food' => Icons.restaurant_rounded,
  'cafe' => Icons.local_cafe_rounded,
  'fuel' => Icons.local_gas_station_rounded,
  'hospital' || 'clinic' || 'pharmacy' => Icons.local_hospital_rounded,
  'school' || 'university' || 'college' => Icons.school_rounded,
  'hotel' => Icons.hotel_rounded,
  'mosque' || 'church' || 'place_of_worship' => Icons.mosque_rounded,
  'bank' => Icons.account_balance_rounded,
  'park' || 'garden' => Icons.park_rounded,
  'airport' || 'aerodrome' => Icons.flight_rounded,
  'car_repair' || 'car_dealer' || 'car' => Icons.car_repair_rounded,
  'gym' || 'fitness_centre' => Icons.fitness_center_rounded,
  'attraction' || 'viewpoint' => Icons.photo_camera_back_rounded,
  _ => Icons.place_rounded,
};

/// "City", "Mall", "Fuel station"... for a kind of place.
String placeKindLabel(String kind) => switch (kind) {
  'pin' => 'Spot on the map',
  'city' => 'City',
  'town' => 'Town',
  'village' || 'hamlet' => 'Village',
  'suburb' || 'neighbourhood' || 'quarter' => 'Area',
  'residential' || 'apartments' => 'Residential area',
  'state' => 'Province',
  'county' || 'district' => 'District',
  'motorway' ||
  'trunk' ||
  'primary' ||
  'secondary' ||
  'tertiary' ||
  'road' ||
  'street' => 'Road',
  'address' || 'house' => 'Address',
  'mall' => 'Mall',
  'shop' => 'Shop',
  'fuel' => 'Fuel station',
  'cafe' => 'Café',
  'fast_food' => 'Fast food',
  'place_of_worship' => 'Place of worship',
  'car_repair' => 'Car repair',
  'car_dealer' => 'Car dealer',
  'attraction' => 'Sight',
  _ =>
    kind.isEmpty
        ? 'Place'
        : '${kind[0].toUpperCase()}${kind.substring(1).replaceAll('_', ' ')}',
};
