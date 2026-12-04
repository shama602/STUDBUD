import 'package:cloud_firestore/cloud_firestore.dart';
import '../engagement/engagement_scorer.dart' show EngagementResult;

/// One EngagementResult, timestamped, ready to write to/read from Firestore.
///
/// This is deliberately a thin wrapper rather than merging into
/// EngagementResult directly — EngagementResult stays a pure, Firestore-free
/// data class so Layer 2 has zero backend dependencies and is easy to unit
/// test on its own.
class EngagementSnapshot {
  final DateTime timestamp;
  final double earAvg;
  final double perclos;
  final double focusScore;
  final double attentionPercentage;
  final String engagementLevel;
  final String fatigueLevel;
  final bool eyesClosed;
  final bool lookingAway;

  const EngagementSnapshot({
    required this.timestamp,
    required this.earAvg,
    required this.perclos,
    required this.focusScore,
    required this.attentionPercentage,
    required this.engagementLevel,
    required this.fatigueLevel,
    required this.eyesClosed,
    required this.lookingAway,
  });

  factory EngagementSnapshot.fromResult(EngagementResult r, {DateTime? at}) {
    return EngagementSnapshot(
      timestamp: at ?? DateTime.now(),
      earAvg: r.earAvg,
      perclos: r.perclos,
      focusScore: r.focusScore,
      attentionPercentage: r.attentionPercentage,
      engagementLevel: r.engagementLevel,
      fatigueLevel: r.fatigueLevel,
      eyesClosed: r.eyesClosed,
      lookingAway: r.lookingAway,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'timestamp': Timestamp.fromDate(timestamp),
      'earAvg': earAvg,
      'perclos': perclos,
      'focusScore': focusScore,
      'attentionPercentage': attentionPercentage,
      'engagementLevel': engagementLevel,
      'fatigueLevel': fatigueLevel,
      'eyesClosed': eyesClosed,
      'lookingAway': lookingAway,
    };
  }

  factory EngagementSnapshot.fromMap(Map<String, dynamic> map) {
    return EngagementSnapshot(
      timestamp: (map['timestamp'] as Timestamp).toDate(),
      earAvg: (map['earAvg'] as num).toDouble(),
      perclos: (map['perclos'] as num).toDouble(),
      focusScore: (map['focusScore'] as num).toDouble(),
      attentionPercentage: (map['attentionPercentage'] as num).toDouble(),
      engagementLevel: map['engagementLevel'] as String,
      fatigueLevel: map['fatigueLevel'] as String,
      eyesClosed: map['eyesClosed'] as bool,
      lookingAway: map['lookingAway'] as bool,
    );
  }
}
