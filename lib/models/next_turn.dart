import 'route_plan.dart';

/// The next thing to do on a route ([step]), how far ahead it is ([inM]),
/// and the step right after it when that comes soon after ([then]).
typedef NextTurn = ({RouteStep step, double inM, RouteStep? then});

/// A step this close after the next one is shown with it ("Then ↰").
const thenWithinM = 150;

/// The next maneuver on [route] with [remainingM] meters left to drive:
/// the first step after leaving that is still ahead (in the end, arriving).
/// Null for a route without turn-by-turn steps.
///
/// Each step's [RouteStep.distanceM] is the road from it to the next step,
/// so a step is as far from the end as its own and the later steps'
/// distances; the driver is [remainingM] from the end.
NextTurn? nextTurn(RouteOption route, double remainingM) {
  final steps = route.steps;
  if (steps.length < 2) return null;
  final toEnd = List<double>.filled(steps.length, 0);
  var sum = 0.0;
  for (var i = steps.length - 1; i >= 0; i--) {
    sum += steps[i].distanceM;
    toEnd[i] = sum;
  }
  for (var i = 1; i < steps.length; i++) {
    final inM = remainingM - toEnd[i];
    if (inM > 0 || i == steps.length - 1) {
      final step = steps[i];
      final soon = i + 1 < steps.length && step.distanceM <= thenWithinM
          ? steps[i + 1]
          : null;
      return (step: step, inM: inM < 0 ? 0.0 : inM, then: soon);
    }
  }
  return null;
}

/// How far to a turn, as a driver reads it: "80 m", "350 m", "1.2 km".
/// Coarser than plain distances (50 m steps), so it doesn't flicker.
String formatTurnDistance(double meters) {
  final rounded = meters >= 100
      ? (meters / 50).round() * 50
      : (meters / 10).round() * 10;
  if (rounded < 1000) return '$rounded m';
  final km = meters / 1000;
  return '${km >= 9.95 ? km.round() : km.toStringAsFixed(1)} km';
}
