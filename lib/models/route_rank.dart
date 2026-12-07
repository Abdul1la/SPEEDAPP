import 'dart:math' as math;

import 'route_plan.dart';

/// What stands out about one way to drive, compared with the other ways.
enum RouteTag {
  fastest('Fastest'),
  shortest('Shortest'),
  easiest('Fewest turns');

  const RouteTag(this.label);
  final String label;
}

/// Steps where the driver has to do something: turn, take a fork or a
/// ramp, go round a roundabout. Following the road, a new road name and
/// merging are not turns.
const _turnSteps = {'turn', 'end of road', 'fork', 'on ramp', 'off ramp'};
const _roundabouts = {'roundabout', 'rotary', 'roundabout turn'};

/// "Continue" where the road itself bends sharply is a turn too.
const _sharp = {'left', 'right', 'sharp left', 'sharp right', 'uturn'};

/// How many times the driver turns on [steps] (see [_turnSteps]).
int countTurns(List<RouteStep> steps) {
  var n = 0;
  for (final s in steps) {
    if (_roundabouts.contains(s.type) ||
        (_turnSteps.contains(s.type) && s.modifier != 'straight') ||
        (s.type == 'continue' && _sharp.contains(s.modifier))) {
      n++;
    }
  }
  return n;
}

extension RouteTurns on RouteOption {
  /// Turns, forks, ramps and roundabouts on the way: fewer is easier.
  int get turns => countTurns(steps);
}

// How much a driver minds each thing, in seconds of driving time.

/// One more turn (a hard way through town is slower and tiring).
const turnCostS = 20;

/// One more kilometer (fuel; a near way is better when the time is close).
const kmCostS = 20;

/// One more speed bump (the routing service's time doesn't slow for them).
const bumpCostS = 10;

/// The best way may be at most this much slower than the fastest:
/// a tenth of the trip, and at least 3 minutes.
int slowestBestS(int fastestS) => fastestS + math.max(180, fastestS ~/ 10);

/// A way's time with its turns, length and bumps added (smaller is
/// better). Turns count only when [withTurns] (every way has its steps).
double routeCost(RouteOption r, {bool withTurns = true}) =>
    r.durationS +
    (withTurns ? turnCostS * r.turns : 0) +
    kmCostS * r.distanceM / 1000 +
    bumpCostS * r.bumps;

/// Every way has turn-by-turn steps, so their turns can be compared.
bool _turnsKnown(List<RouteOption> options) =>
    options.every((r) => r.steps.isNotEmpty);

/// The ways to drive, best first: fast, easy (few turns) and near
/// together, by [routeCost]. Ways much slower than the fastest (see
/// [slowestBestS]) come last, so the first is never a long detour. Equal
/// ways keep the routing service's order.
List<RouteOption> rankRoutes(List<RouteOption> options) {
  if (options.length < 2) return options;
  final fastest = options.map((r) => r.durationS).reduce(math.min);
  final limit = slowestBestS(fastest);
  final withTurns = _turnsKnown(options);
  final ranked = [
    for (var i = 0; i < options.length; i++)
      (
        index: i,
        route: options[i],
        ok: options[i].durationS <= limit,
        cost: routeCost(options[i], withTurns: withTurns),
      ),
  ];
  ranked.sort((a, b) {
    if (a.ok != b.ok) return a.ok ? -1 : 1;
    final byCost = a.cost.compareTo(b.cost);
    return byCost != 0 ? byCost : a.index.compareTo(b.index);
  });
  return [for (final r in ranked) r.route];
}

/// What [options] at [index] is best at among them. Empty when there is
/// only one way, or when all ways are the same in that.
Set<RouteTag> routeTags(List<RouteOption> options, int index) {
  if (options.length < 2 || index < 0 || index >= options.length) {
    return const {};
  }
  final r = options[index];
  bool bestAt(int Function(RouteOption) value) {
    final all = options.map(value);
    final least = all.reduce(math.min);
    return value(r) == least && least < all.reduce(math.max);
  }

  return {
    if (bestAt((o) => o.durationS)) RouteTag.fastest,
    if (bestAt((o) => o.distanceM)) RouteTag.shortest,
    if (_turnsKnown(options) && bestAt((o) => o.turns)) RouteTag.easiest,
  };
}

/// "No turns", "1 turn", "12 turns".
String turnsLabel(int turns) => switch (turns) {
  0 => 'No turns',
  1 => '1 turn',
  _ => '$turns turns',
};
