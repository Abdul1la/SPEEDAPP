import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:new_project/utils/layout.dart';

void main() {
  test('phones stay upright, tablets turn', () {
    expect(Layout.isTablet(const Size(390, 844)), isFalse); // iPhone
    expect(Layout.isTablet(const Size(440, 956)), isFalse); // big iPhone
    expect(Layout.isTablet(const Size(744, 1133)), isTrue); // iPad mini
    expect(Layout.isTablet(const Size(1376, 1032)), isTrue); // iPad 13", across
  });

  test('side column and page width by window size', () {
    // Phones and narrow split views: the phone layout.
    expect(390 >= Layout.wideFrom, isFalse);
    expect(744 >= Layout.wideFrom, isTrue);
    expect(Layout.panelWidth(744), 400);
    expect(Layout.panelWidth(1032), 440);
    expect(Layout.panelWidth(1376), 440);
    // Pages: at least the normal margin, content never wider than 640.
    expect(Layout.sideGutter(390, min: 16), 16);
    expect(Layout.sideGutter(1032, min: 16), 196);
    expect(1376 - 2 * Layout.sideGutter(1376, min: 16), Layout.pageMaxWidth);
  });

  testWidgets('PageWidth: centred, readable width, as tall as its child', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1376, 1032);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topCenter,
          child: PageWidth(child: SizedBox(width: 2000, height: 50)),
        ),
      ),
    );
    final box = tester.getRect(find.byType(SizedBox));
    expect(box.width, Layout.pageMaxWidth);
    expect(box.height, 50);
    expect(box.center.dx, 1376 / 2);
    expect(tester.getSize(find.byType(PageWidth)).height, 50);
  });
}
