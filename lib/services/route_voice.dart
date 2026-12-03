import '../models/route_plan.dart';

/// Words in an alphabet the English phone voice can't read (Arabic,
/// Kurdish, Persian...). Such road names are left out of what it says.
final _otherAlphabet = RegExp(
  r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
);

/// "300 meters", "1.5 kilometers", "12 kilometers" (for the phone voice).
String spokenDistance(int meters) {
  if (meters < 1000) {
    final m = ((meters / 50).round() * 50).clamp(50, 950);
    return '$m meters';
  }
  final km = meters / 1000;
  if (km >= 10) return '${km.round()} kilometers';
  final text = km.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
  return text == '1' ? '1 kilometer' : '$text kilometers';
}

/// "1 minute", "47 minutes", "1 hour 5 minutes".
String spokenDuration(int seconds) {
  final total = (seconds / 60).round().clamp(1, 1 << 30);
  final h = total ~/ 60;
  final m = total % 60;
  String unit(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
  if (h == 0) return unit(m, 'minute');
  return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
}

/// [instruction] as the English voice can say it: a road name in another
/// alphabet is cut off ("Turn right onto ڕێکا زاخۆ" -> "Turn right"); null
/// if nothing readable is left.
String? speakable(String instruction) {
  final text = instruction.trim();
  if (text.isEmpty) return null;
  if (!_otherAlphabet.hasMatch(text)) return text;
  var cut = -1;
  for (final word in const [
    ' onto ',
    ' on ',
    ' toward ',
    ' towards ',
    ' to ',
  ]) {
    final i = text.indexOf(word);
    if (i > 0 && (cut < 0 || i < cut)) cut = i;
  }
  if (cut < 0) return null;
  final head = text.substring(0, cut).trim();
  return _otherAlphabet.hasMatch(head) ? null : head;
}

String _lowerFirst(String s) =>
    s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);

/// What the voice says when a new route was found after leaving the old
/// one: how long it takes now, which way to start (back to the road, or
/// the new way) and the first turn when it comes soon.
/// "New route to Zakho: 45 minutes. Head south on Zakho Road. In 300
/// meters, turn right."
String newRouteSentence(RouteOption route, String to) {
  final name = _otherAlphabet.hasMatch(to) ? '' : ' to $to';
  final out = ['New route$name: ${spokenDuration(route.durationS)}.'];
  final steps = route.steps;
  if (steps.isEmpty) return out.single;
  if (speakable(steps.first.instruction) case final start?) {
    out.add('$start.');
  }
  // The first turn, if it comes within 2 km.
  if (steps.length >= 2 &&
      steps[1].type != 'arrive' &&
      steps.first.distanceM <= 2000) {
    if (speakable(steps[1].instruction) case final turn?) {
      out.add(
        steps.first.distanceM < 50
            ? 'Then ${_lowerFirst(turn)}.'
            : 'In ${spokenDistance(steps.first.distanceM)}, '
                  '${_lowerFirst(turn)}.',
      );
    }
  }
  return out.join(' ');
}
