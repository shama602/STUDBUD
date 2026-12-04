import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/engagement_snapshot.dart';

/// Firestore layout used by this service:
///
/// users/{uid}/sessions/{sessionId}
///     startedAt: Timestamp
///     endedAt: Timestamp | null        (null while the session is live)
///     subject: String | null           (optional, e.g. "Organic Chemistry")
///     snapshots/{autoId}               <- subcollection, one doc per
///                                          EngagementScorer.processFrame()
///                                          call you decide to persist
///                                          (see note in startSession below)
///
/// Keep writing snapshots at a THROTTLED rate (e.g. once every 5-10s, not
/// every camera frame) — Firestore bills per write, and Layer 2 already
/// smooths over a rolling window internally, so per-frame writes would be
/// both expensive and redundant.
class FirestoreService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _sessionsRef(String uid) =>
      _db.collection('users').doc(uid).collection('sessions');

  /// Call once when a study session starts. Returns the new session id —
  /// hang on to it for the rest of the session (logSnapshot/endSession need it).
  Future<String> startSession(String uid, {String? subject}) async {
    final doc = await _sessionsRef(uid).add({
      'startedAt': Timestamp.now(),
      'endedAt': null,
      'subject': subject,
    });
    return doc.id;
  }

  /// Call periodically during the session (see throttling note above) with
  /// the latest EngagementScorer output.
  Future<void> logSnapshot(String uid, String sessionId, EngagementSnapshot snapshot) async {
    await _sessionsRef(uid).doc(sessionId).collection('snapshots').add(snapshot.toMap());
  }

  /// Call once when the study session ends.
  Future<void> endSession(String uid, String sessionId) async {
    await _sessionsRef(uid).doc(sessionId).update({'endedAt': Timestamp.now()});
  }

  /// Fetch the last [limit] completed sessions with their snapshots, for
  /// feeding into GeminiService as behavioral history context.
  Future<List<Map<String, dynamic>>> fetchRecentSessionHistory(
    String uid, {
    int limit = 5,
  }) async {
    final sessionsSnap = await _sessionsRef(uid)
        .where('endedAt', isNull: false)
        .orderBy('endedAt', descending: true)
        .limit(limit)
        .get();

    final history = <Map<String, dynamic>>[];
    for (final sessionDoc in sessionsSnap.docs) {
      final snapshotsSnap = await sessionDoc.reference
          .collection('snapshots')
          .orderBy('timestamp')
          .get();

      final snapshots = snapshotsSnap.docs
          .map((d) => EngagementSnapshot.fromMap(d.data()).toMap())
          .toList();

      history.add({
        'sessionId': sessionDoc.id,
        'startedAt': (sessionDoc.data()['startedAt'] as Timestamp).toDate().toIso8601String(),
        'endedAt': (sessionDoc.data()['endedAt'] as Timestamp).toDate().toIso8601String(),
        'subject': sessionDoc.data()['subject'],
        'snapshots': snapshots,
      });
    }
    return history;
  }
}
