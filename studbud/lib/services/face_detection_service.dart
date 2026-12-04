import 'package:face_detection_tflite/face_detection_tflite.dart'
    show FaceDetector;
// The package's web barrel does not re-export its Face result type.
// ignore: implementation_imports
import 'package:face_detection_tflite/src/shared/face_types.dart' show Face;
import 'package:web/web.dart' as web;

/// Web face detection over a playing browser video element.
///
/// The web example uses getUserMedia + HTMLVideoElement and passes the video
/// directly to detectFacesFromVideo; no CameraImage conversion is involved.
class FaceDetectionService {
  FaceDetector? _detector;
  Future<void>? _initialization;

  Future<void> init() {
    if (_detector != null) return Future<void>.value();
    return _initialization ??= _createDetector();
  }

  Future<void> _createDetector() async {
    try {
      _detector = await FaceDetector.create();
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  /// Detects a face in the current frame of a playing HTML video element.
  /// Returns null when no face is detected. Call [init] before using this.
  Future<Face?> detectFromVideoFrame(web.HTMLVideoElement video) async {
    final detector = _detector;
    if (detector == null) {
      throw StateError('FaceDetectionService.init() must be called first.');
    }

    final List<Face> faces =
        await (detector as dynamic).detectFacesFromVideo(video);
    return faces.isEmpty ? null : faces.first;
  }

  Future<void> dispose() async {
    final detector = _detector;
    _detector = null;
    final initialization = _initialization;
    _initialization = null;

    if (detector != null) {
      await detector.dispose();
    } else if (initialization != null) {
      await initialization;
      await _detector?.dispose();
      _detector = null;
    }
  }
}
