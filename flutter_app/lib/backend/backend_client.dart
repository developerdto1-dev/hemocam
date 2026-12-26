import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum ConnectionStatus { disconnected, connecting, connected }

/// The immutable view of live backend state consumed by the UI.
///
/// Frame bytes are intentionally kept out of this state and exposed via
/// [BackendClient.frame] so a new frame does not rebuild the whole page.
@immutable
class BackendState {
  const BackendState({
    this.running = false,
    this.status = 'Idle',
    this.lastError,
    this.fps = 0,
    this.previewFps = 0,
    this.framesProcessed = 0,
    this.framesDropped = 0,
    this.detectMs = 0,
    this.swapMs = 0,
    this.uptime = 0,
    this.resolution,
    this.captureFps = 0,
    this.provider,
    this.vcamDevice,
    this.sourcePath,
    this.sourceReady = false,
    this.cameraIndex,
    this.cameras = const [],
    this.manyFaces = false,
    this.mouthMask = false,
    this.mirror = false,
    this.showFps = true,
    this.faceEnhancer = false,
    this.poissonBlend = false,
    this.opacity = 1.0,
    this.sharpness = 0.0,
    this.virtualCam = false,
    this.detSize = 320,
    this.previewFpsCap = 24,
    this.captureResolution = '640x480',
    this.frameSeq = -1,
    this.hasFrame = false,
    this.virtualCamAvailable,
    this.virtualCamDevices = const [],
    this.virtualCamHint,
  });

  final bool running;
  final String status;
  final String? lastError;
  final double fps;
  final double previewFps;
  final int framesProcessed;
  final int framesDropped;
  final double detectMs;
  final double swapMs;
  final double uptime;
  final String? resolution;
  final double captureFps;
  final String? provider;
  final String? vcamDevice;
  final String? sourcePath;
  final bool sourceReady;
  final int? cameraIndex;
  final List<CameraInfo> cameras;

  final bool manyFaces;
  final bool mouthMask;
  final bool mirror;
  final bool showFps;
  final bool faceEnhancer;
  final bool poissonBlend;
  final double opacity;
  final double sharpness;
  final bool virtualCam;
  final int detSize;
  final int previewFpsCap;
  final String captureResolution;

  final int frameSeq;
  final bool hasFrame;

  final bool? virtualCamAvailable;
  final List<CameraInfo> virtualCamDevices;
  final String? virtualCamHint;

  BackendState copyWith({
    bool? running,
    String? status,
    String? lastError,
    bool clearError = false,
    double? fps,
    double? previewFps,
    int? framesProcessed,
    int? framesDropped,
    double? detectMs,
    double? swapMs,
    double? uptime,
    String? resolution,
    double? captureFps,
    String? provider,
    String? vcamDevice,
    String? sourcePath,
    bool? sourceReady,
    int? cameraIndex,
    List<CameraInfo>? cameras,
    bool? manyFaces,
    bool? mouthMask,
    bool? mirror,
    bool? showFps,
    bool? faceEnhancer,
    bool? poissonBlend,
    double? opacity,
    double? sharpness,
    bool? virtualCam,
    int? detSize,
    int? previewFpsCap,
    String? captureResolution,
    int? frameSeq,
    bool? hasFrame,
    bool? virtualCamAvailable,
    List<CameraInfo>? virtualCamDevices,
    String? virtualCamHint,
  }) {
    return BackendState(
      running: running ?? this.running,
      status: status ?? this.status,
      lastError: clearError ? null : (lastError ?? this.lastError),
      fps: fps ?? this.fps,
      previewFps: previewFps ?? this.previewFps,
      framesProcessed: framesProcessed ?? this.framesProcessed,
      framesDropped: framesDropped ?? this.framesDropped,
      detectMs: detectMs ?? this.detectMs,
      swapMs: swapMs ?? this.swapMs,
      uptime: uptime ?? this.uptime,
      resolution: resolution ?? this.resolution,
      captureFps: captureFps ?? this.captureFps,
      provider: provider ?? this.provider,
      vcamDevice: vcamDevice ?? this.vcamDevice,
      sourcePath: sourcePath ?? this.sourcePath,
      sourceReady: sourceReady ?? this.sourceReady,
      cameraIndex: cameraIndex ?? this.cameraIndex,
      cameras: cameras ?? this.cameras,
      manyFaces: manyFaces ?? this.manyFaces,
      mouthMask: mouthMask ?? this.mouthMask,
      mirror: mirror ?? this.mirror,
      showFps: showFps ?? this.showFps,
      faceEnhancer: faceEnhancer ?? this.faceEnhancer,
      poissonBlend: poissonBlend ?? this.poissonBlend,
      opacity: opacity ?? this.opacity,
      sharpness: sharpness ?? this.sharpness,
      virtualCam: virtualCam ?? this.virtualCam,
      detSize: detSize ?? this.detSize,
      previewFpsCap: previewFpsCap ?? this.previewFpsCap,
      captureResolution: captureResolution ?? this.captureResolution,
      frameSeq: frameSeq ?? this.frameSeq,
      hasFrame: hasFrame ?? this.hasFrame,
      virtualCamAvailable: virtualCamAvailable ?? this.virtualCamAvailable,
      virtualCamDevices: virtualCamDevices ?? this.virtualCamDevices,
      virtualCamHint: virtualCamHint ?? this.virtualCamHint,
    );
  }

  /// The JSON options payload sent to the backend.
  Map<String, dynamic> optionsPayload() => {
        'many_faces': manyFaces,
        'mouth_mask': mouthMask,
        'live_mirror': mirror,
        'show_fps': showFps,
        'face_enhancer': faceEnhancer,
        'poisson_blend': poissonBlend,
        'opacity': opacity,
        'sharpness': sharpness,
        'virtual_cam': virtualCam,
        'det_size': detSize,
        'preview_fps': previewFpsCap,
        'capture_resolution': captureResolution,
      };
}

@immutable
class CameraInfo {
  const CameraInfo({required this.index, required this.name});
  final int index;
  final String name;

  static CameraInfo fromJson(Map<String, dynamic> json) => CameraInfo(
        index: (json['index'] as num?)?.toInt() ?? 0,
        name: (json['name'] as String?) ?? 'Camera',
      );
}

/// Talks to the local `backend_server.py` over WebSocket and exposes an
/// immutable [BackendState] plus typed commands.
///
/// [frame] is a dedicated notifier so the preview image can update without
/// rebuilding the control panel (the main source of UI jank/flicker).
class BackendClient extends ChangeNotifier {
  BackendClient({
    String? host,
    int? port,
    this.autoConnect = true,
  })  : _host = host ?? Platform.environment['DLC_BACKEND_HOST'] ?? '127.0.0.1',
        _port = port ?? _envPort();

  static int _envPort() {
    final raw = Platform.environment['DLC_BACKEND_PORT'];
    return int.tryParse(raw ?? '') ?? 8765;
  }

  final String _host;
  final int _port;
  final bool autoConnect;

  BackendState _state = const BackendState();
  BackendState get state => _state;

  /// Latest preview JPEG bytes (decoded by the backend). `null` when idle.
  final ValueNotifier<Uint8List?> frame = ValueNotifier<Uint8List?>(null);

  ConnectionStatus _status = ConnectionStatus.disconnected;
  ConnectionStatus get status => _status;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  bool _disposed = false;
  int _reconnectAttempt = 0;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

  Uri get wsUri => Uri.parse('ws://$_host:$_port');

  void _emit(BackendState next) {
    _state = next;
    if (!_disposed) notifyListeners();
  }

  void _clearFrame() {
    frame.value = null;
    _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  Future<void> connect() async {
    if (_disposed || _status == ConnectionStatus.connecting || _status == ConnectionStatus.connected) {
      return;
    }
    _status = ConnectionStatus.connecting;
    _emit(_state.copyWith(status: 'Connecting to backend…', clearError: true));
    final channel = WebSocketChannel.connect(wsUri);
    _channel = channel;
    try {
      await channel.ready;
      if (_disposed || _channel != channel) return;
      _status = ConnectionStatus.connected;
      _reconnectAttempt = 0;
      _emit(_state.copyWith(status: 'Connected'));
      _sub = channel.stream.listen(
        _onMessage,
        onError: (Object e) {
          _emit(_state.copyWith(lastError: '$e'));
          _onClosed();
        },
        onDone: _onClosed,
        cancelOnError: false,
      );
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) => _send({'cmd': 'ping'}));
      _send({'cmd': 'get_state'});
      _send({'cmd': 'list_cameras'});
      _send({'cmd': 'virtual_cam_status'});
    } catch (e) {
      if (_disposed || _channel != channel) return;
      _status = ConnectionStatus.disconnected;
      _emit(_state.copyWith(status: 'Backend offline', lastError: _describe(e)));
      _scheduleReconnect();
    }
  }

  String _describe(Object e) {
    final s = '$e';
    if (s.contains('Connection refused') || s.contains('SocketException')) {
      return 'Backend not running. Start it with ./run_heimaocam.sh or press "Start backend".';
    }
    return s;
  }

  void _onClosed() {
    if (_disposed) return;
    _sub?.cancel();
    _sub = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    final hadChannel = _channel != null;
    _channel = null;
    _status = ConnectionStatus.disconnected;
    if (hadChannel) {
      _emit(_state.copyWith(status: 'Disconnected — reconnecting…'));
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || !autoConnect || _reconnectTimer?.isActive == true) return;
    final delay = Duration(milliseconds: 800 + (_reconnectAttempt.clamp(0, 6) * 400));
    _reconnectAttempt++;
    _reconnectTimer = Timer(delay, () {
      if (!_disposed) connect();
    });
  }

  void _send(Map<String, dynamic> msg) {
    final ch = _channel;
    if (ch == null || _status != ConnectionStatus.connected) return;
    ch.sink.add(jsonEncode(msg));
  }

  void _onMessage(dynamic data) {
    if (data is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'frame':
        _onFrame(msg);
      case 'cameras':
        _onCameras(msg);
      case 'state':
        _onState(msg);
      case 'saved':
        _emit(_state.copyWith(status: 'Frame saved'));
      case 'virtual_cam_status':
        _onVirtualCamStatus(msg);
      case 'virtual_cameras':
        _onVirtualCameras(msg);
      case 'error':
        _emit(_state.copyWith(status: 'Error', lastError: msg['message']?.toString()));
      case 'pong':
        break;
    }
  }

  void _onVirtualCamStatus(Map<String, dynamic> msg) {
    final items = (msg['devices'] as List?) ?? const [];
    final devices = items
        .whereType<Map>()
        .map((e) => CameraInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    _emit(_state.copyWith(
      virtualCamAvailable: msg['available'] == true,
      virtualCamDevices: devices,
      virtualCamHint: msg['hint']?.toString(),
    ));
  }

  void _onVirtualCameras(Map<String, dynamic> msg) {
    final items = (msg['items'] as List?) ?? const [];
    final devices = items
        .whereType<Map>()
        .map((e) => CameraInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    _emit(_state.copyWith(virtualCamDevices: devices));
  }

  void _onFrame(Map<String, dynamic> msg) {
    final seq = (msg['seq'] as num?)?.toInt() ?? -1;
    final b64 = msg['jpeg'] as String?;
    if (b64 == null || b64.isEmpty || seq <= _state.frameSeq) return;
    final now = DateTime.now();
    // ~30fps cap to keep decode + paint cost predictable on modest machines.
    if (now.difference(_lastFrameAt).inMilliseconds < 33) return;
    try {
      final bytes = base64Decode(b64);
      _lastFrameAt = now;
      frame.value = bytes;
      // Update lightweight frame metadata without forcing a full-page rebuild
      // on every single frame. The preview listens to [frame] directly.
      final wasHasFrame = _state.hasFrame;
      _state = _state.copyWith(frameSeq: seq, hasFrame: true);
      if (!wasHasFrame && !_disposed) notifyListeners();
    } catch (_) {}
  }

  void _onCameras(Map<String, dynamic> msg) {
    final items = (msg['items'] as List?) ?? const [];
    final cameras = items
        .whereType<Map>()
        .map((e) => CameraInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    int? cam = _state.cameraIndex;
    if (cam == null && cameras.isNotEmpty) cam = cameras.first.index;
    _emit(_state.copyWith(cameras: cameras, cameraIndex: cam));
  }

  void _onState(Map<String, dynamic> msg) {
    final opts = (msg['options'] as Map?)?.cast<String, dynamic>() ?? const {};
    double toD(dynamic v, double fallback) => v is num ? v.toDouble() : fallback;
    int toI(dynamic v, int fallback) => v is num ? v.toInt() : fallback;

    _emit(_state.copyWith(
      running: msg['running'] == true,
      status: (msg['status'] ?? _state.status).toString(),
      lastError: msg['last_error']?.toString(),
      fps: toD(msg['fps'], _state.fps),
      previewFps: toD(msg['preview_fps'], _state.previewFps),
      framesProcessed: toI(msg['frames_processed'], _state.framesProcessed),
      framesDropped: toI(msg['frames_dropped'], _state.framesDropped),
      detectMs: toD(msg['detect_ms'], _state.detectMs),
      swapMs: toD(msg['swap_ms'], _state.swapMs),
      uptime: toD(msg['uptime'], _state.uptime),
      resolution: msg['resolution']?.toString(),
      captureFps: toD(msg['capture_fps'], _state.captureFps),
      provider: msg['provider']?.toString(),
      vcamDevice: msg['vcam_device']?.toString(),
      sourcePath: msg['source_path']?.toString() ?? _state.sourcePath,
      sourceReady: msg['source_ready'] == true,
      cameraIndex: msg['camera_index'] is num ? toI(msg['camera_index'], 0) : _state.cameraIndex,
      manyFaces: opts['many_faces'] == true,
      mouthMask: opts['mouth_mask'] == true,
      mirror: opts['live_mirror'] == true,
      showFps: opts['show_fps'] != false,
      faceEnhancer: opts['face_enhancer'] == true,
      poissonBlend: opts['poisson_blend'] == true,
      opacity: toD(opts['opacity'], _state.opacity),
      sharpness: toD(opts['sharpness'], _state.sharpness),
      virtualCam: opts['virtual_cam'] == true || msg['virtual_cam'] == true,
      detSize: toI(opts['det_size'], _state.detSize),
      previewFpsCap: toI(opts['preview_fps'], _state.previewFpsCap),
      captureResolution: (opts['capture_resolution'] ?? _state.captureResolution).toString(),
    ));
  }

  // ---- typed commands ----

  void getState() => _send({'cmd': 'get_state'});
  void listCameras() => _send({'cmd': 'list_cameras'});
  void checkVirtualCam() => _send({'cmd': 'virtual_cam_status'});

  void setSource(String path) {
    _emit(_state.copyWith(sourcePath: path, status: 'Loading source face…', clearError: true));
    _send({'cmd': 'set_source', 'path': path});
  }

  void start() {
    _clearFrame();
    _emit(_state.copyWith(status: 'Starting…', clearError: true, hasFrame: false, frameSeq: -1));
    _send({
      'cmd': 'start',
      'camera_index': _state.cameraIndex ?? 0,
      'options': _state.optionsPayload(),
    });
  }

  void stop() {
    _clearFrame();
    _emit(_state.copyWith(running: false, status: 'Stopping…', hasFrame: false, frameSeq: -1));
    _send({'cmd': 'stop'});
  }

  void applyOptions() {
    _send({'cmd': 'set_options', 'options': _state.optionsPayload()});
  }

  void saveFrame(String path) {
    _send({'cmd': 'save_frame', 'path': path});
  }

  /// Mutators that update local state immediately and push to the backend.
  void toggleVirtualCam(bool v) => _emit(_state.copyWith(virtualCam: v));
  void toggleMirror(bool v) => _emit(_state.copyWith(mirror: v));
  void toggleManyFaces(bool v) => _emit(_state.copyWith(manyFaces: v));
  void toggleMouthMask(bool v) => _emit(_state.copyWith(mouthMask: v));
  void toggleFaceEnhancer(bool v) => _emit(_state.copyWith(faceEnhancer: v));
  void togglePoissonBlend(bool v) => _emit(_state.copyWith(poissonBlend: v));
  void toggleShowFps(bool v) => _emit(_state.copyWith(showFps: v));
  void setOpacity(double v) => _emit(_state.copyWith(opacity: v));
  void setSharpness(double v) => _emit(_state.copyWith(sharpness: v));
  void setDetSize(int v) => _emit(_state.copyWith(detSize: v));
  void setCaptureResolution(String v) => _emit(_state.copyWith(captureResolution: v));
  void selectCamera(int index) => _emit(_state.copyWith(cameraIndex: index));

  /// Applies a quality preset: sets det_size, preview fps, and jpeg quality
  /// traded off for speed vs. accuracy.
  void applyPreset(PerformancePreset preset) {
    final (detSize, previewFps) = switch (preset) {
      PerformancePreset.performance => (160, 30),
      PerformancePreset.balanced => (320, 24),
      PerformancePreset.quality => (640, 15),
    };
    _emit(_state.copyWith(detSize: detSize, previewFpsCap: previewFps));
    applyOptions();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
    frame.dispose();
    super.dispose();
  }
}

enum PerformancePreset { performance, balanced, quality }
