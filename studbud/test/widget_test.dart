import 'package:flutter_test/flutter_test.dart';

import 'package:studbud/engagement/engagement_scorer.dart';
import 'package:studbud/main.dart';

void main() {
  testWidgets('StudBud home screen presents the study session controls',
      (tester) async {
    await tester.pumpWidget(const StudBudApp());
    expect(find.text('StudBud'), findsWidgets);
    expect(find.text('Start study session'), findsOneWidget);
  });

  test('EngagementScorer produces a reasonable focus score', () {
    final scorer = EngagementScorer();
    final result = scorer.processFrame(
      FrameFeatures(
        leftEye: EyeLandmarks(
          outerCorner: const Point2D(0, 0),
          topLid1: const Point2D(0, 0.3),
          topLid2: const Point2D(0, 0.2),
          innerCorner: const Point2D(1, 0),
          bottomLid2: const Point2D(0, 1.2),
          bottomLid1: const Point2D(0, 1.0),
        ),
        rightEye: EyeLandmarks(
          outerCorner: const Point2D(0, 0),
          topLid1: const Point2D(0, 0.3),
          topLid2: const Point2D(0, 0.2),
          innerCorner: const Point2D(1, 0),
          bottomLid2: const Point2D(0, 1.2),
          bottomLid1: const Point2D(0, 1.0),
        ),
        headPose: const HeadPose(yawDeg: 0, pitchDeg: 0, rollDeg: 0),
        timestamp: DateTime.now(),
      ),
    );

    expect(result.focusScore, inInclusiveRange(0.0, 100.0));
    expect(result.engagementLevel, isNotEmpty);
  });
}
