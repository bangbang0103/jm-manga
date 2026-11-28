import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/widgets/zoomable_viewer.dart';

void main() {
  group('ZoomableViewer.buildDoubleTapZoomMatrix', () {
    test('keeps tapped point aligned and clamps translation inside bounds', () {
      const size = Size(400, 800);

      final centerMatrix = ZoomableViewer.buildDoubleTapZoomMatrix(
        viewportSize: size,
        focalPoint: const Offset(200, 400),
        targetScale: 2.5,
      );
      expect(centerMatrix.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      final centerTx = centerMatrix.getTranslation();
      expect(centerTx.x, closeTo(-300, 1e-6));
      expect(centerTx.y, closeTo(-600, 1e-6));

      final topLeftMatrix = ZoomableViewer.buildDoubleTapZoomMatrix(
        viewportSize: size,
        focalPoint: Offset.zero,
        targetScale: 2.5,
      );
      final topLeftTx = topLeftMatrix.getTranslation();
      expect(topLeftTx.x, closeTo(0, 1e-6));
      expect(topLeftTx.y, closeTo(0, 1e-6));

      final bottomRightMatrix = ZoomableViewer.buildDoubleTapZoomMatrix(
        viewportSize: size,
        focalPoint: const Offset(400, 800),
        targetScale: 2.5,
      );
      final bottomRightTx = bottomRightMatrix.getTranslation();
      expect(bottomRightTx.x, closeTo(-600, 1e-6));
      expect(bottomRightTx.y, closeTo(-1200, 1e-6));
    });

    test('returns identity for invalid viewport or non-zoom scale', () {
      expect(
        ZoomableViewer.buildDoubleTapZoomMatrix(
          viewportSize: Size.zero,
          focalPoint: Offset.zero,
          targetScale: 2.5,
        ).isIdentity(),
        isTrue,
      );
      expect(
        ZoomableViewer.buildDoubleTapZoomMatrix(
          viewportSize: const Size(400, 800),
          focalPoint: const Offset(100, 100),
          targetScale: 1.0,
        ).isIdentity(),
        isTrue,
      );
    });
  });

  group('ZoomableViewer widget', () {
    testWidgets('double tap zooms in and out cleanly', (tester) async {
      final controller = TransformationController();
      addTearDown(controller.dispose);
      final zoomEvents = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: ZoomableViewer(
                controller: controller,
                animationDuration: Duration.zero,
                onZoomChanged: zoomEvents.add,
                child: const SizedBox.expand(child: ColoredBox(color: Colors.amber)),
              ),
            ),
          ),
        ),
      );

      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6));

      // 首次双击放大到 2.5x。
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(200, 300));
      await tester.pump();

      expect(controller.value.getMaxScaleOnAxis(), closeTo(2.5, 1e-6));
      expect(zoomEvents, [true]);

      // 再次双击还原到 1.0x。
      await tester.tapAt(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(200, 300));
      await tester.pumpAndSettle();

      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6));
      expect(zoomEvents, [true, false]);
    });

    testWidgets('pinch gesture zooms image smoothly', (tester) async {
      final controller = TransformationController();
      addTearDown(controller.dispose);
      final zoomEvents = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: ZoomableViewer(
                controller: controller,
                onZoomChanged: zoomEvents.add,
                child: const SizedBox.expand(child: ColoredBox(color: Colors.blue)),
              ),
            ),
          ),
        ),
      );

      final pointer1 = await tester.startGesture(const Offset(180, 300));
      final pointer2 = await tester.startGesture(const Offset(220, 300));
      await tester.pump();

      await pointer1.moveTo(const Offset(100, 300));
      await pointer2.moveTo(const Offset(300, 300));
      await tester.pump();

      await pointer1.up();
      await pointer2.up();
      await tester.pumpAndSettle();

      expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));
      expect(zoomEvents, contains(true));
    });

    testWidgets('single tap fires onTapUp after double tap disambiguation', (
      tester,
    ) async {
      TapUpDetails? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: ZoomableViewer(
                onTapUp: (details) => tapped = details,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );

      await tester.tapAt(const Offset(150, 220));
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));

      expect(tapped, isNotNull);
      expect(tapped!.localPosition, const Offset(150, 220));
    });
  });
}
