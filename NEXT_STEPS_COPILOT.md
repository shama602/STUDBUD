# StudBud — Next Steps (Current State: camera/scorer not wired, score hardcoded to 82)

Do these in exact order. Steps marked (YOU) are manual — Copilot cannot
do them. Steps marked (COPILOT) are prompts to paste in, one at a time,
waiting for each to finish before starting the next.

---

## Step 1 (YOU) — Install CMake
This is currently blocking `flutter test` entirely, fix it first:
1. Download from https://cmake.org/download/ (Windows x64 installer)
2. During install, check **"Add CMake to system PATH"**
3. Close and reopen your terminal / VS Code
4. Run `flutter test` again and confirm it gets past the CMake error
   (it may still show other failures — that's fine, just confirm CMake
   itself is no longer the blocker)

## Step 2 (YOU) — Add Android to Firebase
Your Firebase config currently only covers web; camera/face detection
needs a real Android device or emulator:
```
flutterfire configure
```
Run this again, and make sure **Android** is checked this time. Confirm
afterward that `lib/firebase_options.dart` now has an `android` section.

---

## Step 3 (COPILOT) — Android camera permission
```
Add camera permission to the Android app: add
<uses-permission android:name="android.permission.CAMERA" /> to
android/app/src/main/AndroidManifest.xml, and confirm minSdkVersion in
android/app/build.gradle is at least 21 (required by camera and
face_detection_tflite).
```

## Step 4 (COPILOT) — Face detection service
```
Create lib/services/face_detection_service.dart with a class
FaceDetectionService that:
- Holds a single FaceDetector instance, created once via an async
  init() method calling FaceDetector.create() from the
  face_detection_tflite package.
- Exposes Future<Face?> detectFromCameraImage(CameraImage image) that
  runs detection and returns the first detected Face, or null if none
  found. Check the face_detection_tflite package's own bundled example
  app (in its pub.dev Example tab, or example/ folder under
  .pub-cache) for the correct CameraImage-to-model-input conversion for
  whatever version is installed — don't improvise a YUV/BGRA conversion
  from scratch if the package already ships a working one.
- Exposes dispose() to release the detector.
Keep this class UI-free (no imports from lib/screens/).
```

## Step 5 (COPILOT) — Adapt EngagementScorer for eye-open probabilities
```
Edit lib/engagement/engagement_scorer.dart:
- Keep the existing EyeLandmarks/EAR path in the file as-is, don't
  delete it.
- Add a parallel, simpler path: allow FrameFeatures to optionally carry
  leftEyeOpenProbability and rightEyeOpenProbability (nullable doubles,
  0.0=closed to 1.0=open) instead of EyeLandmarks.
- In processFrame(), if the probability fields are populated, treat
  eyesClosed as true when their average drops below 0.4, and feed that
  same average into the existing PERCLOS window logic in place of the
  EAR-derived value, so the downstream focus-score math is unchanged.
Show me the diff before finalizing so I can confirm the fusion logic
still behaves the same way.
```

## Step 6 (COPILOT) — Wire the camera stream into detection
```
In lib/screens/study_session_screen.dart, after the camera preview is
showing, start an image stream via
cameraController.startImageStream((CameraImage image) { ... }) and pass
each frame to FaceDetectionService.detectFromCameraImage(). Throttle to
roughly 10-15 detections/second using a bool _isDetecting guard so
frames aren't queued up on slower devices. If no face is found, treat
that frame as maximum "looking away" for EngagementScorer rather than
skipping it.
```

## Step 7 (COPILOT) — Map Face → FrameFeatures and replace the hardcoded score
```
Add a function that builds a FrameFeatures from a Face using
face.headEulerAngleX (pitch), face.headEulerAngleY (yaw),
face.headEulerAngleZ (roll), and face.leftEyeOpenProbability /
face.rightEyeOpenProbability. On each throttled detection result from
Step 6, call this mapping function, then
engagementScorer.processFrame(...), and replace the hard-coded 82
focus score in study_session_screen.dart with the real returned
EngagementResult's focusScore/engagementLevel/fatigueLevel, updating
the on-screen indicator live.
```

## Step 8 (COPILOT) — Connect start/end buttons to Firestore
```
Wire the existing start/pause/end buttons in
study_session_screen.dart to FirestoreService and AuthService:
- On start: sign in anonymously if needed, call
  firestoreService.startSession(uid), store the returned sessionId.
- Every 8-10 seconds while the session is running (Timer.periodic, not
  every frame): call firestoreService.logSnapshot(uid, sessionId,
  EngagementSnapshot.fromResult(latestResult)) with the latest scorer
  output.
- On end / on dispose: cancel the timer, call
  firestoreService.endSession(uid, sessionId).
```

## Step 9 (COPILOT) — Firestore security rules
```
Create firestore.rules at the project root: a user may only read/write
documents under users/{uid}/** where {uid} matches their own
authenticated auth.uid; deny everything else by default. Create
firebase.json if missing, configured so
`firebase deploy --only firestore:rules` deploys these rules. Confirm
Firestore Database is actually created for this project in the
Firebase console before deploying (check, don't assume).
```

## Step 10 (COPILOT) — Study plan trigger
```
Add a button that, when tapped, calls
firestoreService.fetchRecentSessionHistory(uid), passes the result to
geminiService.generateStudyPlan(sessionHistory: ...), and displays the
returned text. Show a clear on-screen error message (not a crash) if
the Gemini call fails, e.g. missing/invalid API key.
```

## Step 11 (COPILOT) — Expand tests
```
Expand tests for lib/engagement/engagement_scorer.dart to cover: (a)
low eye-open probability for several consecutive frames -> eyesClosed
becomes true and focusScore drops, (b) head pose beyond the configured
threshold -> lookingAway becomes true, (c) reset() returns the scorer
to a neutral state. Construct FrameFeatures directly in the test, no
real camera or Firebase needed.
```

---

## After Step 11
At this point you should be able to: open the app, see your live
camera-driven focus score (not 82), start/end a session that writes to
Firestore, and tap a button that returns a real Gemini-generated study
plan. That's your full working prototype. Come back after this and
we'll talk about calibration (the 0.4 eye-probability threshold and
head-pose angle threshold are literature defaults, not tuned to your
camera/lighting yet) and locking the Gemini key behind a Cloud Function
before anyone but you uses the app.
