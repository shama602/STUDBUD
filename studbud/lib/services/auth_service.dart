import 'package:firebase_auth/firebase_auth.dart';

/// Thin wrapper around Firebase Auth.
///
/// Starts with anonymous sign-in (zero UI needed to get a working user id
/// for Firestore documents). Swap in email/password or Google sign-in later
/// by changing only what's inside this class — FirestoreService and
/// GeminiService only ever ask for `currentUserId`, so nothing downstream
/// needs to change when you upgrade this.
class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  String? get currentUserId => _auth.currentUser?.uid;

  Future<String> signInAnonymously() async {
    final existing = _auth.currentUser;
    if (existing != null) return existing.uid;

    final credential = await _auth.signInAnonymously();
    final uid = credential.user?.uid;
    if (uid == null) {
      throw StateError('Anonymous sign-in succeeded but returned no user id.');
    }
    return uid;
  }

  Future<void> signOut() => _auth.signOut();
}
