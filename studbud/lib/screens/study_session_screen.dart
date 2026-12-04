import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../engagement/engagement_scorer.dart';
import '../models/engagement_snapshot.dart';
import '../services/auth_service.dart';
import '../services/face_detection_service.dart';
import '../services/firestore_service.dart';

class StudySessionScreen extends StatefulWidget {
  const StudySessionScreen({super.key, this.subject});

  final String? subject;

  @override
  State<StudySessionScreen> createState() => _StudySessionScreenState();
}

class _StudySessionScreenState extends State<StudySessionScreen> {
  static int _nextViewId = 0;

  final AuthService _authService = AuthService();
  final FaceDetectionService _faceDetectionService = FaceDetectionService();
  final FirestoreService _firestoreService = FirestoreService();
  final EngagementScorer _engagementScorer = EngagementScorer();
  final web.HTMLVideoElement _video = web.HTMLVideoElement()
    ..autoplay = true
    ..muted = true
    ..playsInline = true;

  late final String _viewType = 'studbud-camera-${_nextViewId++}';
  web.MediaStream? _mediaStream;
  Timer? _detectionTimer;
  Timer? _loggingTimer;
  EngagementResult? _latestResult;
  String? _sessionUid;
  String? _sessionId;
  bool _isDetectorReady = false;
  bool _isCameraReady = false;
  bool _isSessionActive = false;
  bool _isDetecting = false;
  bool _isLoggingSnapshot = false;
  String _statusText = 'Loading face detector…';

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _video,
    );
    unawaited(_initializeDetector());
  }

  Future<void> _initializeDetector() async {
    try {
      await _faceDetectionService.init();
      if (!mounted) return;
      setState(() {
        _isDetectorReady = true;
        _statusText = 'Ready to begin';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _statusText = 'Could not load face detector: $error');
    }
  }

  Future<void> _toggleSession() async {
    if (_isSessionActive) {
      _detectionTimer?.cancel();
      _loggingTimer?.cancel();
      setState(() {
        _isSessionActive = false;
        _statusText = 'Session paused';
      });
      return;
    }

    if (_mediaStream != null) {
      setState(() {
        _isSessionActive = true;
        _statusText = 'Tracking focus and engagement';
      });
      _startDetectionTimer();
      _startLoggingTimer();
      return;
    }

    await _startCameraSession();
  }

  Future<void> _startCameraSession() async {
    if (!_isDetectorReady) return;
    setState(() => _statusText = 'Requesting front camera…');

    try {
      await _startFirestoreSession();
      if (!mounted) return;

      final constraints = web.MediaStreamConstraints(
        audio: false.toJS,
        video: web.MediaTrackConstraints(
          facingMode: 'user'.toJS,
          width: web.ConstrainULongRange(ideal: 640),
          height: web.ConstrainULongRange(ideal: 480),
        ),
      );
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(constraints)
          .toDart;
      _mediaStream = stream;
      _video.srcObject = stream;
      await _video.play().toDart;
      await _waitForVideoMetadata();

      if (!mounted) {
        _releaseCamera();
        await _endFirestoreSession();
        return;
      }

      _engagementScorer.reset();
      setState(() {
        _isCameraReady = true;
        _isSessionActive = true;
        _statusText = 'Tracking focus and engagement';
      });
      _startDetectionTimer();
      _startLoggingTimer();
    } catch (error) {
      _releaseCamera();
      await _endFirestoreSession();
      if (!mounted) return;
      setState(() => _statusText = 'Could not start camera: $error');
    }
  }

  Future<void> _startFirestoreSession() async {
    if (_sessionUid != null && _sessionId != null) return;

    final uid =
        _authService.currentUserId ?? await _authService.signInAnonymously();
    final sessionId = await _firestoreService.startSession(
      uid,
      subject: widget.subject,
    );

    if (!mounted) {
      try {
        await _firestoreService.endSession(uid, sessionId);
      } catch (error) {
        debugPrint('Could not close session during screen teardown: $error');
      }
      return;
    }

    _sessionUid = uid;
    _sessionId = sessionId;
    _latestResult = null;
  }

  Future<void> _waitForVideoMetadata() async {
    if (_video.videoWidth > 0 && _video.videoHeight > 0) return;

    final completer = Completer<void>();
    void onMetadata(web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }

    final handler = onMetadata.toJS;
    _video.addEventListener('loadedmetadata', handler);
    try {
      if (_video.videoWidth > 0 && _video.videoHeight > 0) return;
      await completer.future.timeout(const Duration(seconds: 10));
    } finally {
      _video.removeEventListener('loadedmetadata', handler);
    }
  }

  void _startDetectionTimer() {
    _detectionTimer?.cancel();
    _detectionTimer = Timer.periodic(
      const Duration(milliseconds: 85),
      (_) => unawaited(_detectFrame()),
    );
  }

  void _startLoggingTimer() {
    _loggingTimer?.cancel();
    _loggingTimer = Timer.periodic(
      const Duration(seconds: 9),
      (_) => unawaited(_logLatestSnapshot()),
    );
  }

  Future<void> _logLatestSnapshot() async {
    final uid = _sessionUid;
    final sessionId = _sessionId;
    final result = _latestResult;
    if (!_isSessionActive ||
        _isLoggingSnapshot ||
        uid == null ||
        sessionId == null ||
        result == null) {
      return;
    }

    _isLoggingSnapshot = true;
    try {
      await _firestoreService.logSnapshot(
        uid,
        sessionId,
        EngagementSnapshot.fromResult(result),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save focus snapshot: $error')),
        );
      }
    } finally {
      _isLoggingSnapshot = false;
    }
  }

  Future<void> _detectFrame() async {
    if (_isDetecting || !_isSessionActive) return;
    _isDetecting = true;

    try {
      final face = await _faceDetectionService.detectFromVideoFrame(_video);
      if (face != null) {
        print(
          'Raw face: '
          'headEulerAngleX=${face.headEulerAngleX}, '
          'headEulerAngleY=${face.headEulerAngleY}, '
          'headEulerAngleZ=${face.headEulerAngleZ}, '
          'leftEyeOpenProbability=${face.leftEyeOpenProbability}, '
          'rightEyeOpenProbability=${face.rightEyeOpenProbability}',
        );
      } else {
        print('Raw face: no face detected');
      }

      final timestamp = DateTime.now();
      final features = face == null
          ? FrameFeatures(
              leftEyeOpenProbability: 1.0,
              rightEyeOpenProbability: 1.0,
              headPose: const HeadPose(
                yawDeg: 180,
                pitchDeg: 0,
                rollDeg: 0,
              ),
              timestamp: timestamp,
            )
          : FrameFeatures(
              leftEyeOpenProbability: face.leftEyeOpenProbability ?? 1.0,
              rightEyeOpenProbability: face.rightEyeOpenProbability ?? 1.0,
              headPose: HeadPose(
                pitchDeg: face.headEulerAngleX ?? 0,
                yawDeg: face.headEulerAngleY ?? 0,
                rollDeg: face.headEulerAngleZ ?? 0,
              ),
              timestamp: timestamp,
            );
      final result = _engagementScorer.processFrame(features);
      print(
        'Engagement result: perclos=${result.perclos}, '
        'focusScore=${result.focusScore}, '
        'lookingAway=${result.lookingAway}',
      );

      if (!mounted) return;
      setState(() {
        _latestResult = result;
        _statusText = face == null
            ? 'No face detected; counted as looking away'
            : 'Tracking focus and engagement';
      });
    } catch (error) {
      if (mounted) setState(() => _statusText = 'Detection failed: $error');
    } finally {
      _isDetecting = false;
    }
  }

  Future<void> _endSession() async {
    _detectionTimer?.cancel();
    _loggingTimer?.cancel();
    _releaseCamera();
    setState(() {
      _isSessionActive = false;
      _isCameraReady = false;
      _statusText = 'Session ended';
    });
    await _endFirestoreSession();
  }

  Future<void> _endFirestoreSession() async {
    _loggingTimer?.cancel();
    _loggingTimer = null;
    final uid = _sessionUid;
    final sessionId = _sessionId;
    _sessionUid = null;
    _sessionId = null;

    if (uid == null || sessionId == null) return;
    try {
      await _firestoreService.endSession(uid, sessionId);
    } catch (error) {
      debugPrint('Could not mark study session as ended: $error');
    }
  }

  void _releaseCamera() {
    final stream = _mediaStream;
    _mediaStream = null;
    if (stream != null) {
      for (final track in stream.getTracks().toDart) {
        track.stop();
      }
    }
    _video.srcObject = null;
  }

  @override
  void dispose() {
    _detectionTimer?.cancel();
    _loggingTimer?.cancel();
    _releaseCamera();
    unawaited(_endFirestoreSession());
    unawaited(_faceDetectionService.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _latestResult;

    return Scaffold(
      appBar: AppBar(title: const Text('Study session')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.subject ?? 'General study',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 20),
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      HtmlElementView(viewType: _viewType),
                      if (!_isCameraReady)
                        ColoredBox(
                          color: Colors.black,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                _statusText,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Current focus score'),
                      const SizedBox(height: 8),
                      Text(
                        result == null
                            ? '--'
                            : '${result.focusScore.toStringAsFixed(0)}%',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: result == null
                            ? null
                            : (result.focusScore / 100).clamp(0.0, 1.0),
                      ),
                      const SizedBox(height: 16),
                      Text('Engagement: ${result?.engagementLevel ?? '--'}'),
                      Text('Fatigue: ${result?.fatigueLevel ?? '--'}'),
                      const SizedBox(height: 8),
                      Text(
                        _statusText,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: _isDetectorReady ? _toggleSession : null,
                    icon: Icon(_isSessionActive
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded),
                    label: Text(_isSessionActive
                        ? 'Pause session'
                        : _isCameraReady
                            ? 'Resume session'
                            : 'Start session'),
                  ),
                  if (_isCameraReady)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(_endSession()),
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('End session'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Back'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
