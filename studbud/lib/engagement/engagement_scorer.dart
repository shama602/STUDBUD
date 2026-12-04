// engagement_scorer.dart
//
// StudBud — Layer 2: Engagement Prediction AI (Option A: deterministic fusion)
// ---------------------------------------------------------------------------
// Turns the landmarks/head-pose that Layer 1 (MediaPipe via face_detection_tflite)
// already extracts into the four outputs your architecture slide promises:
//   - Engagement Level     (Very Low / Low / High / Very High — DAiSEE-style)
//   - Focus Score          (0-100)
//   - Fatigue Level        (Low / Medium / High)
//   - Attention Percentage (0-100)
//
// Method: EAR (Soukupová & Čech, 2016) + PERCLOS (FHWA/NHTSA drowsiness
// standard) + head-pose deviation + blink-rate-vs-baseline, fused with
// fixed weights over a rolling time window. No training, no dataset,
// no GPU — this is meant to be your v1, swappable later for a trained
// TFLite classifier with the SAME input/output shape (see bottom of file).
//
// -----------------------------------------------------------------------
// HOW TO FEED IT FROM face_detection_tflite
// -----------------------------------------------------------------------
// For each `Face` you get back from face_detection_tflite:
//   - Left/right eye landmark points  -> map into EyeLandmarks (6 pts each,
//     same convention as the classic 68-point eye: [outer, top1, top2,
//     inner, bottom2, bottom1]). The package's `face.eyes.left/right`
//     71-point eye mesh contains these; pick the 6 EAR-relevant indices,
//     or use `face.landmarks` eye-contour points if you're on the
//     468/478-point mesh output.
//   - Head pose (pitch/yaw/roll)      -> face.headPose (already in degrees,
//     ML-Kit-compatible convention per the package docs).
//   - Wrap both + a timestamp into a FrameFeatures and call
//     `scorer.processFrame(features)` once per processed camera frame.
//
// -----------------------------------------------------------------------

import 'dart:collection';
import 'dart:math' as math;

/// A single 2D point (pixel or normalized coordinates — just be consistent).
class Point2D {
  final double x;
  final double y;
  const Point2D(this.x, this.y);

  double distanceTo(Point2D other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}

/// Six landmark points for one eye, in this fixed order:
/// [outerCorner, topLid1, topLid2, innerCorner, bottomLid2, bottomLid1]
/// (the standard 6-point EAR convention).
class EyeLandmarks {
  final Point2D outerCorner;
  final Point2D topLid1;
  final Point2D topLid2;
  final Point2D innerCorner;
  final Point2D bottomLid2;
  final Point2D bottomLid1;

  const EyeLandmarks({
    required this.outerCorner,
    required this.topLid1,
    required this.topLid2,
    required this.innerCorner,
    required this.bottomLid2,
    required this.bottomLid1,
  });

  /// Eye Aspect Ratio — Soukupová & Čech (2016).
  /// EAR = (||p2-p6|| + ||p3-p5||) / (2 * ||p1-p4||)
  double get ear {
    final vertical1 = topLid1.distanceTo(bottomLid1);
    final vertical2 = topLid2.distanceTo(bottomLid2);
    final horizontal = outerCorner.distanceTo(innerCorner);
    if (horizontal == 0) return 0;
    return (vertical1 + vertical2) / (2.0 * horizontal);
  }
}

/// Head orientation in degrees (ML-Kit / face_detection_tflite convention).
class HeadPose {
  final double yawDeg; // left/right turn
  final double pitchDeg; // up/down tilt
  final double rollDeg; // ear-to-shoulder tilt
  const HeadPose(
      {required this.yawDeg, required this.pitchDeg, required this.rollDeg});
}

/// Everything Layer 2 needs from one processed camera frame.
class FrameFeatures {
  final EyeLandmarks? leftEye;
  final EyeLandmarks? rightEye;
  final double? leftEyeOpenProbability;
  final double? rightEyeOpenProbability;
  final HeadPose headPose;
  final DateTime timestamp;

  const FrameFeatures({
    this.leftEye,
    this.rightEye,
    this.leftEyeOpenProbability,
    this.rightEyeOpenProbability,
    required this.headPose,
    required this.timestamp,
  });
}

/// The four outputs your architecture slide specifies.
class EngagementResult {
  final double earAvg;
  final double perclos;
  final double focusScore; // 0-100
  final double attentionPercentage; // 0-100
  final String engagementLevel; // Very Low / Low / High / Very High
  final String fatigueLevel; // Low / Medium / High
  final bool eyesClosed;
  final bool lookingAway;

  const EngagementResult({
    required this.earAvg,
    required this.perclos,
    required this.focusScore,
    required this.attentionPercentage,
    required this.engagementLevel,
    required this.fatigueLevel,
    required this.eyesClosed,
    required this.lookingAway,
  });

  @override
  String toString() =>
      'Engagement($engagementLevel, focus=${focusScore.toStringAsFixed(1)}, '
      'attention=${attentionPercentage.toStringAsFixed(1)}%, fatigue=$fatigueLevel, '
      'EAR=${earAvg.toStringAsFixed(3)}, PERCLOS=${(perclos * 100).toStringAsFixed(1)}%)';
}

/// Internal per-frame sample kept in the rolling window.
class _Sample {
  final DateTime timestamp;
  final double ear;
  final bool eyesClosed;
  final bool lookingAway;
  final bool isBlinkEdge; // true on the frame a closed->open transition happens
  _Sample(this.timestamp, this.ear, this.eyesClosed, this.lookingAway,
      this.isBlinkEdge);
}

/// Tunable thresholds — start with these, adjust after a few real sessions.
class EngagementScorerConfig {
  /// EAR below this = eye considered closed. Typical range 0.18-0.25;
  /// recalibrate per-user if you add a calibration step later.
  final double earClosedThreshold;

  /// Head yaw/pitch beyond this many degrees = "looking away".
  final double headPoseAwayThresholdDeg;

  /// Rolling window length used for PERCLOS and blink-rate. The short
  /// default lets live focus respond promptly to recent behavior.
  final Duration window;

  /// Expected "alert" blink rate (blinks/min) used as the fatigue baseline.
  /// Normal resting blink rate is ~15-20/min; drowsiness typically drives
  /// this up (or, in sustained eye closure, effectively to zero).
  final double baselineBlinksPerMinute;

  /// Consecutive closed-eye frames required before applying the immediate
  /// sustained-closure focus penalty.
  final int sustainedClosureFrameThreshold;

  const EngagementScorerConfig({
    this.earClosedThreshold = 0.21,
    this.headPoseAwayThresholdDeg = 25.0,
    this.window = const Duration(seconds: 12),
    this.baselineBlinksPerMinute = 17.0,
    this.sustainedClosureFrameThreshold = 4,
  });
}

/// Layer 2 — Engagement Prediction AI (Option A: deterministic fusion).
///
/// Usage:
///   final scorer = EngagementScorer();
///   // ... once per processed frame:
///   final result = scorer.processFrame(features);
///   print(result); // or push result fields to Firebase / your dashboard
class EngagementScorer {
  final EngagementScorerConfig config;
  final Queue<_Sample> _window = Queue<_Sample>();
  bool _prevEyesClosed = false;
  int _consecutiveClosedFrames = 0;

  EngagementScorer({this.config = const EngagementScorerConfig()});

  EngagementResult processFrame(FrameFeatures f) {
    // Prefer eye-open probabilities when provided; retain EAR for callers
    // that supply landmark geometry.
    final leftProbability = f.leftEyeOpenProbability;
    final rightProbability = f.rightEyeOpenProbability;
    late final double eyeMetricAvg;
    late final bool eyesClosed;
    if (leftProbability != null && rightProbability != null) {
      eyeMetricAvg = (leftProbability + rightProbability) / 2.0;
      eyesClosed = eyeMetricAvg < 0.4;
    } else {
      final leftEye = f.leftEye;
      final rightEye = f.rightEye;
      if (leftEye == null || rightEye == null) {
        throw ArgumentError(
          'Provide both eye-open probabilities or both eye landmark sets.',
        );
      }
      eyeMetricAvg = (leftEye.ear + rightEye.ear) / 2.0;
      eyesClosed = eyeMetricAvg < config.earClosedThreshold;
    }

    if (eyesClosed) {
      _consecutiveClosedFrames++;
    } else {
      _consecutiveClosedFrames = 0;
    }

    // 2. Head-pose deviation — "looking away" if yaw or pitch exceeds threshold.
    final lookingAway =
        f.headPose.yawDeg.abs() > config.headPoseAwayThresholdDeg ||
            f.headPose.pitchDeg.abs() > config.headPoseAwayThresholdDeg;

    // 3. Blink edge detection (closed -> open transition counts as one blink).
    final isBlinkEdge = _prevEyesClosed && !eyesClosed;
    _prevEyesClosed = eyesClosed;

    // 4. Push into rolling window, trim anything older than `window`.
    _window.addLast(
      _Sample(f.timestamp, eyeMetricAvg, eyesClosed, lookingAway, isBlinkEdge),
    );
    final cutoff = f.timestamp.subtract(config.window);
    while (_window.isNotEmpty && _window.first.timestamp.isBefore(cutoff)) {
      _window.removeFirst();
    }

    // 5. PERCLOS — fraction of the window spent with eyes closed.
    final perclos = _window.isEmpty
        ? 0.0
        : _window.where((s) => s.eyesClosed).length / _window.length;

    // 6. Blink rate over the window, normalized to blinks/minute.
    final windowSeconds = _window.isEmpty
        ? 1.0
        : f.timestamp.difference(_window.first.timestamp).inMilliseconds /
            1000.0;
    final blinkCount = _window.where((s) => s.isBlinkEdge).length;
    final blinksPerMinute =
        windowSeconds > 0 ? (blinkCount / windowSeconds) * 60.0 : 0.0;

    // 7. Fraction of the window spent looking away.
    final lookingAwayFraction = _window.isEmpty
        ? 0.0
        : _window.where((s) => s.lookingAway).length / _window.length;

    // 8. Fuse into a single Focus Score (0-100), weights sum to 100.
    //    Tune these three weights once you have real session data.
    const double perclosWeight = 30.0;
    const double lookingAwayWeight = 35.0;
    const double blinkDeviationWeight = 5.0;
    const double sustainedClosurePenalty = 45.0;

    final blinkThreshold = config.baselineBlinksPerMinute * 1.5;
    final blinkDeviation = blinksPerMinute > blinkThreshold
        ? (blinksPerMinute - blinkThreshold) / config.baselineBlinksPerMinute
        : 0.0;
    final blinkPenalty = blinkDeviationWeight * blinkDeviation.clamp(0.0, 1.0);
    final immediateClosurePenalty =
        _consecutiveClosedFrames >= config.sustainedClosureFrameThreshold
            ? sustainedClosurePenalty
            : 0.0;

    final focusScore = (100.0 -
            perclosWeight * perclos -
            lookingAwayWeight * lookingAwayFraction -
            blinkPenalty -
            immediateClosurePenalty)
        .clamp(0.0, 100.0);

    final attentionPercentage =
        focusScore; // same scale, kept separate for clarity/UI naming

    // 9. Map continuous score -> the four discrete levels your slide names.
    final engagementLevel = _engagementLevelFromScore(focusScore);
    final fatigueLevel = _fatigueLevelFromSignals(perclos, blinkDeviation);

    return EngagementResult(
      earAvg: eyeMetricAvg,
      perclos: perclos,
      focusScore: focusScore,
      attentionPercentage: attentionPercentage,
      engagementLevel: engagementLevel,
      fatigueLevel: fatigueLevel,
      eyesClosed: eyesClosed,
      lookingAway: lookingAway,
    );
  }

  String _engagementLevelFromScore(double score) {
    if (score >= 75) return 'Very High';
    if (score >= 50) return 'High';
    if (score >= 25) return 'Low';
    return 'Very Low';
  }

  String _fatigueLevelFromSignals(double perclos, double blinkDeviation) {
    if (perclos >= 0.40 || blinkDeviation >= 0.8) return 'High';
    if (perclos >= 0.15 || blinkDeviation >= 0.4) return 'Medium';
    return 'Low';
  }

  /// Call this when a new study session starts so one user's stale window
  /// doesn't bleed into the next session.
  void reset() {
    _window.clear();
    _prevEyesClosed = false;
    _consecutiveClosedFrames = 0;
  }
}

// -----------------------------------------------------------------------
// UPGRADE PATH (Option B, later): a trained TFLite model
// -----------------------------------------------------------------------
// When you train a real classifier (Random Forest / small MLP on DAiSEE
// landmark features, exported to .tflite), keep the same public contract:
// a function that takes FrameFeatures (or the same underlying feature
// vector: EAR, PERCLOS, head-pose, blink rate) and returns an
// EngagementResult. That way Layer 1 and Layer 3 never need to change —
// you only swap what happens inside `processFrame`.
