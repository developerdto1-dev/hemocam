import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../backend/backend_client.dart';
import '../theme.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.client});

  final BackendClient client;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  BackendClient get client => widget.client;
  BackendState get s => client.state;

  @override
  void initState() {
    super.initState();
    if (client.autoConnect) client.connect();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: client,
      builder: (context, _) {
        return Scaffold(
          appBar: _buildAppBar(),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 980;
              final panel = _buildControlPanel();
              final preview = _buildPreview();
              if (wide) {
                return Row(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 340, maxWidth: 400),
                      child: SizedBox(
                        width: constraints.maxWidth * 0.32 < 340
                            ? 340
                            : (constraints.maxWidth * 0.32 > 400 ? 400 : constraints.maxWidth * 0.32),
                        child: panel,
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: preview),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(
                    flex: 5,
                    child: preview,
                  ),
                  const Divider(height: 1),
                  Expanded(
                    flex: 6,
                    child: panel,
                  ),
                ],
              );
            },
          ),
          bottomNavigationBar: _buildStatusBar(),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final connecting = client.status == ConnectionStatus.connecting;
    return AppBar(
      backgroundColor: HcColors.surface,
      titleSpacing: 16,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset('assets/logo_256.png', height: 34, width: 34),
          ),
          const SizedBox(width: 10),
          const Text('HeimaoCam', style: TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
      actions: [
        if (s.running)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: HcColors.live.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: HcColors.live.withValues(alpha: 0.5)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(color: HcColors.live, live: true, size: 8),
                SizedBox(width: 6),
                Text('LIVE', style: TextStyle(color: HcColors.live, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: 1.2)),
              ],
            ),
          ),
        const SizedBox(width: 8),
        _ConnectionChip(status: client.status),
        IconButton(
          tooltip: 'Reconnect',
          onPressed: connecting ? null : client.connect,
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _buildControlPanel() {
    return DecoratedBox(
      decoration: const BoxDecoration(color: HcColors.surface),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          const SectionHeader('Source face'),
          _SourceCard(state: s, client: client),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _pickSource,
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: const Text('Select source image'),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Save current frame',
                child: IconButton.outlined(
                  onPressed: s.hasFrame ? _saveFrame : null,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Tip: you can hot-swap the source image while live is running.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: HcColors.muted),
          ),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 14),
          _LiveToggle(state: s, client: client),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 14),
          const SectionHeader('Camera'),
          _CameraSelector(state: s, client: client),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 14),
          SectionHeader('Video call', trailing: _VideoCallRefreshButton(client: client)),
          _VideoCallCard(state: s, client: client),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 14),
          const SectionHeader('Output & effects'),
          _EffectsList(state: s, client: client),
          const SizedBox(height: 14),
          LabeledSlider(
            label: 'Opacity',
            valueText: s.opacity.toStringAsFixed(2),
            value: s.opacity,
            onChanged: (v) => client.setOpacity(v),
            onChangeEnd: (_) => client.applyOptions(),
          ),
          LabeledSlider(
            label: 'Sharpness',
            valueText: s.sharpness.toStringAsFixed(2),
            value: s.sharpness,
            onChanged: (v) => client.setSharpness(v),
            onChangeEnd: (_) => client.applyOptions(),
          ),
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 14),
          const SectionHeader('Performance'),
          _PresetSelector(state: s, client: client),
          const SizedBox(height: 12),
          _DropdownRow(
            label: 'Detection size',
            value: s.detSize,
            options: const {
              160: '160 · fastest',
              320: '320 · balanced',
              640: '640 · accurate',
            },
            onChanged: (v) {
              client.setDetSize(v);
              client.applyOptions();
            },
          ),
          const SizedBox(height: 10),
          _DropdownRow(
            label: 'Capture resolution',
            value: s.captureResolution,
            options: const {
              '640x480': '640 × 480',
              '960x540': '960 × 540',
              '1280x720': '1280 × 720',
              '1920x1080': '1920 × 1080',
            },
            onChanged: (v) {
              client.setCaptureResolution(v);
              client.applyOptions();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    return Container(
      color: HcColors.previewBg,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 72),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: HcColors.hairline),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: ValueListenableBuilder<Uint8List?>(
                    valueListenable: client.frame,
                    builder: (context, bytes, _) {
                      if (bytes == null) {
                        return _EmptyPreview(running: s.running);
                      }
                      return Image.memory(
                        bytes,
                        gaplessPlayback: true,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.low,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          if (s.virtualCam && s.running)
            Positioned(
              top: 24,
              right: 24,
              child: _Badge(
                icon: Icons.cast_connected,
                label: s.vcamDevice != null && s.vcamDevice!.isNotEmpty ? 'Virtual cam: ${s.vcamDevice}' : 'Virtual camera',
              ),
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _TelemetryStrip(state: s),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBar() {
    final err = s.lastError;
    final connected = client.status == ConnectionStatus.connected;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: HcColors.surface,
        border: Border(top: BorderSide(color: HcColors.hairline)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          final statusText = err != null && err.isNotEmpty ? err : s.status;
          final meta = <Widget>[
            _StatusMeta('FPS', s.fps.toStringAsFixed(1), accent: true),
            _StatusMeta('Res', s.resolution ?? '—'),
            _StatusMeta('Engine', s.provider ?? 'CPU'),
          ];
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      s.running ? Icons.videocam : Icons.videocam_off_outlined,
                      size: 18,
                      color: s.running ? HcColors.live : HcColors.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: err != null ? HcColors.live : (connected ? HcColors.text : HcColors.muted),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 14, runSpacing: 6, children: meta),
              ],
            );
          }
          return Row(
            children: [
              Icon(
                s.running ? Icons.videocam : Icons.videocam_off_outlined,
                size: 18,
                color: s.running ? HcColors.live : HcColors.muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: err != null ? HcColors.live : (connected ? HcColors.text : HcColors.muted),
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              ...meta.expand((w) => [w, const SizedBox(width: 16)]).toList()..removeLast(),
            ],
          );
        },
      ),
    );
  }

  Future<void> _pickSource() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
      dialogTitle: 'Select source face image',
    );
    final path = result?.files.single.path;
    if (path == null || path.isEmpty) return;
    client.setSource(path);
  }

  Future<void> _saveFrame() async {
    final out = await FilePicker.platform.saveFile(
      dialogTitle: 'Save current frame',
      fileName: 'heimacam-${DateTime.now().millisecondsSinceEpoch}.png',
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
    );
    if (out == null || out.isEmpty) return;
    client.saveFrame(out);
  }
}

class _ConnectionChip extends StatelessWidget {
  const _ConnectionChip({required this.status});
  final ConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      ConnectionStatus.connected => ('Backend connected', HcColors.ok),
      ConnectionStatus.connecting => ('Connecting…', HcColors.warn),
      ConnectionStatus.disconnected => ('Backend offline', HcColors.live),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: HcColors.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: HcColors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusDot(color: color, live: status == ConnectionStatus.connecting),
          const SizedBox(width: 7),
          Text(label, style: const TextStyle(fontSize: 12, color: HcColors.text)),
        ],
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    final path = state.sourcePath;
    final ready = state.sourceReady;
    Widget child;
    if (path != null && path.isNotEmpty) {
      child = Image.file(
        File(path),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, _, __) => _sourcePlaceholder('Source unreadable'),
      );
    } else {
      child = _sourcePlaceholder('No source image');
    }
    return AspectRatio(
      aspectRatio: 16 / 10,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: HcColors.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: HcColors.hairline),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0x88000000)],
                    stops: [0.55, 1.0],
                  ),
                ),
              ),
              if (path != null)
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: HcColors.hairline),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusDot(color: ready ? HcColors.ok : HcColors.live, size: 7),
                        const SizedBox(width: 6),
                        Text(
                          ready ? 'Face detected' : 'No face detected',
                          style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourcePlaceholder(String message) {
    return Container(
      color: HcColors.surfaceAlt,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.face_retouching_natural, size: 40, color: HcColors.faint),
          const SizedBox(height: 8),
          Text(message, style: const TextStyle(color: HcColors.muted, fontSize: 12)),
        ],
      ),
    );
  }
}

class _LiveToggle extends StatelessWidget {
  const _LiveToggle({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    final running = state.running;
    final canStart = client.status == ConnectionStatus.connected && state.sourcePath != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: running
              ? client.stop
              : (canStart
                  ? client.start
                  : () {
                      if (client.status != ConnectionStatus.connected) client.connect();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Select a source image first.')),
                      );
                    }),
          style: FilledButton.styleFrom(
            backgroundColor: running ? HcColors.live : HcColors.accent,
            foregroundColor: running ? Colors.white : HcColors.onAccent,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          icon: Icon(running ? Icons.stop : Icons.play_arrow, size: 20),
          label: Text(running ? 'Stop live' : 'Start live', style: const TextStyle(fontSize: 15)),
        ),
        const SizedBox(height: 8),
        if (!running)
          OutlinedButton.icon(
            onPressed: client.status == ConnectionStatus.connected ? null : () => _startBackend(context),
            icon: const Icon(Icons.terminal, size: 16),
            label: const Text('Start backend'),
          ),
      ],
    );
  }

  Future<void> _startBackend(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final candidates = <String>[
      '${Directory.current.path}/backend_server.py',
      '${Directory.current.path}/../backend_server.py',
      '${Platform.environment['DLC_ROOT'] ?? ''}/backend_server.py',
    ];
    String? script;
    for (final c in candidates) {
      if (c.isNotEmpty && File(c).existsSync()) {
        script = c;
        break;
      }
    }
    if (script == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('backend_server.py not found. Run it from the repo root.')),
      );
      return;
    }
    final root = File(script).parent.path;
    final isWindows = Platform.isWindows;
    // Windows venv lives at venv\Scripts\python.exe and the bare interpreter
    // is `python`; Linux/macOS use .venv/bin/python and `python3`.
    final venvPy = isWindows ? '$root\\venv\\Scripts\\python.exe' : '$root/.venv/bin/python';
    final py = File(venvPy).existsSync() ? venvPy : (isWindows ? 'python' : 'python3');
    try {
      await Process.start(py, [script], workingDirectory: root, mode: ProcessStartMode.detached);
      messenger.showSnackBar(const SnackBar(content: Text('Starting backend…')));
      await Future<void>.delayed(const Duration(seconds: 1));
      client.connect();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Failed to start backend: $e')));
    }
  }
}

class _CameraSelector extends StatelessWidget {
  const _CameraSelector({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: state.cameras.any((c) => c.index == state.cameraIndex) ? state.cameraIndex : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Camera', isDense: true),
            items: state.cameras
                .map((c) => DropdownMenuItem<int>(
                      value: c.index,
                      child: Text('${c.name} (${c.index})', overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: state.running ? null : (v) => client.selectCamera(v ?? 0),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.outlined(
          tooltip: 'Refresh cameras',
          onPressed: client.listCameras,
          icon: const Icon(Icons.video_call_outlined, size: 18),
        ),
      ],
    );
  }
}

class _VideoCallRefreshButton extends StatelessWidget {
  const _VideoCallRefreshButton({required this.client});
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: client.checkVirtualCam,
      borderRadius: BorderRadius.circular(6),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text('Check', style: TextStyle(fontSize: 12, color: HcColors.accent)),
      ),
    );
  }
}

class _VideoCallCard extends StatelessWidget {
  const _VideoCallCard({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    final available = state.virtualCamAvailable;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HcColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HcColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusDot(
                color: available == true
                    ? HcColors.ok
                    : (available == null ? HcColors.warn : HcColors.live),
                size: 8,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  available == true
                      ? 'Virtual camera ready'
                      : (available == null ? 'Checking virtual camera…' : 'Virtual camera not installed'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (available == true && state.virtualCamDevices.isNotEmpty)
            Text(
              state.virtualCamDevices.map((d) => '/dev/video${d.index} · ${d.name}').join('\n'),
              style: telemetryStyle(size: 12, color: HcColors.ok),
            ),
          if (available == false) ...[
            const SizedBox(height: 4),
            Text(
              state.virtualCamHint ?? 'Run ./setup_virtual_cam.sh to install v4l2loopback.',
              style: const TextStyle(fontSize: 12, color: HcColors.muted, height: 1.4),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _runVideoCallSetup(context, client),
              icon: const Icon(Icons.terminal, size: 16),
              label: const Text('Install & load (asks sudo)'),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Output to virtual camera',
                  style: TextStyle(fontSize: 13),
                ),
              ),
              Switch(
                value: state.virtualCam,
                onChanged: (v) {
                  client.toggleVirtualCam(v);
                  client.applyOptions();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Launches the virtual-camera setup script in a terminal so the user can type
/// their sudo password. The script is idempotent: it skips work if the module
/// is already installed and loaded.
Future<void> _runVideoCallSetup(BuildContext context, BackendClient client) async {
  final messenger = ScaffoldMessenger.of(context);
  if (Platform.isWindows) {
    // On Windows the virtual camera is OBS Virtual Camera (bundled with OBS
    // Studio), not a kernel module. pyvirtualcam auto-detects it once OBS is
    // installed and its "Virtual Camera" is started.
    messenger.showSnackBar(
      const SnackBar(
        content: Text('On Windows: install OBS Studio, then start its "Virtual Camera". No sudo needed.'),
        duration: Duration(seconds: 6),
      ),
    );
    return;
  }
  final candidates = <String>[
    '${Directory.current.path}/setup_virtual_cam.sh',
    '${Directory.current.path}/../setup_virtual_cam.sh',
    '${Platform.environment['DLC_ROOT'] ?? ''}/setup_virtual_cam.sh',
  ];
  String? script;
  for (final c in candidates) {
    if (c.isNotEmpty && File(c).existsSync()) {
      script = c;
      break;
    }
  }
  if (script == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('setup_virtual_cam.sh not found. Run it from the repo root.')),
    );
    return;
  }
  final terminals = <List<String>>[
    ['x-terminal-emulator', '-e'],
    ['gnome-terminal', '--'],
    ['konsole', '-e'],
    ['xfce4-terminal', '-e'],
    ['xterm', '-e'],
  ];
  for (final term in terminals) {
    try {
      final exe = term.first;
      final which = await Process.run('which', [exe]);
      if ((which.stdout as String).trim().isEmpty) continue;
      await Process.start(exe, [...term.skip(1), 'bash', script], mode: ProcessStartMode.detached);
      messenger.showSnackBar(const SnackBar(content: Text('Setup script launched — type your sudo password in the terminal.')));
      await Future<void>.delayed(const Duration(seconds: 8));
      client.checkVirtualCam();
      return;
    } catch (_) {
      // try next terminal
    }
  }
  messenger.showSnackBar(const SnackBar(content: Text('No terminal found. Run ./setup_virtual_cam.sh manually.')));
}

class _EffectsList extends StatelessWidget {
  const _EffectsList({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ToggleRow(
          icon: Icons.cast,
          title: 'Virtual camera',
          subtitle: 'Send output to v4l2loopback for Zoom / Meet / Discord.',
          value: state.virtualCam,
          onChanged: (v) {
            client.toggleVirtualCam(v);
            client.applyOptions();
          },
        ),
        ToggleRow(
          icon: Icons.flip,
          title: 'Mirror preview',
          value: state.mirror,
          onChanged: (v) {
            client.toggleMirror(v);
            client.applyOptions();
          },
        ),
        ToggleRow(
          icon: Icons.group_outlined,
          title: 'Many faces',
          value: state.manyFaces,
          onChanged: (v) {
            client.toggleManyFaces(v);
            client.applyOptions();
          },
        ),
        ToggleRow(
          icon: Icons.masks_outlined,
          title: 'Mouth mask',
          value: state.mouthMask,
          onChanged: (v) {
            client.toggleMouthMask(v);
            client.applyOptions();
          },
        ),
        ToggleRow(
          icon: Icons.auto_fix_high,
          title: 'Face enhancer',
          subtitle: 'Improves detail; can reduce FPS on CPU.',
          value: state.faceEnhancer,
          onChanged: (v) {
            client.toggleFaceEnhancer(v);
            client.applyOptions();
          },
        ),
        ToggleRow(
          icon: Icons.blur_on,
          title: 'Blend (Poisson)',
          subtitle: 'Seamless color/edge blend so the face sits naturally. Costs more CPU.',
          value: state.poissonBlend,
          onChanged: (v) {
            client.togglePoissonBlend(v);
            client.applyOptions();
          },
        ),
      ],
    );
  }
}

class _PresetSelector extends StatelessWidget {
  const _PresetSelector({required this.state, required this.client});
  final BackendState state;
  final BackendClient client;

  @override
  Widget build(BuildContext context) {
    PerformancePreset? current;
    if (state.detSize == 160) current = PerformancePreset.performance;
    if (state.detSize == 320) current = PerformancePreset.balanced;
    if (state.detSize == 640) current = PerformancePreset.quality;
    return SegmentedButton<PerformancePreset>(
      segments: const [
        ButtonSegment(value: PerformancePreset.performance, label: Text('Fast')),
        ButtonSegment(value: PerformancePreset.balanced, label: Text('Balanced')),
        ButtonSegment(value: PerformancePreset.quality, label: Text('Quality')),
      ],
      selected: {current ?? PerformancePreset.balanced},
      onSelectionChanged: (sel) => client.applyPreset(sel.first),
      showSelectedIcon: false,
    );
  }
}

class _DropdownRow extends StatelessWidget {
  const _DropdownRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final dynamic value;
  final Map<dynamic, String> options;
  final ValueChanged<dynamic> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<dynamic>(
      initialValue: options.containsKey(value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: options.entries
          .map((e) => DropdownMenuItem<dynamic>(value: e.key, child: Text(e.value)))
          .toList(),
      onChanged: onChanged,
    );
  }
}

class _EmptyPreview extends StatelessWidget {
  const _EmptyPreview({required this.running});
  final bool running;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.videocam_outlined, size: 72, color: HcColors.faint),
        const SizedBox(height: 12),
        Text(
          running ? 'Waiting for frames…' : 'Live preview will appear here',
          style: const TextStyle(color: HcColors.muted, fontSize: 14),
        ),
        const SizedBox(height: 8),
        const Text(
          'Select a source image, then start live.',
          style: TextStyle(color: HcColors.faint, fontSize: 12),
        ),
      ],
    );
  }
}

class _TelemetryStrip extends StatelessWidget {
  const _TelemetryStrip({required this.state});
  final BackendState state;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: HcColors.panel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HcColors.hairline),
        boxShadow: const [
          BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 8)),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              TelemetryItem(label: 'FPS', value: state.fps.toStringAsFixed(1), accent: HcColors.accent),
              const SizedBox(width: 22),
              TelemetryItem(label: 'Preview', value: '${state.previewFps.toStringAsFixed(1)} fps'),
              const SizedBox(width: 22),
              TelemetryItem(label: 'Detect', value: '${state.detectMs.toStringAsFixed(0)} ms'),
              const SizedBox(width: 22),
              TelemetryItem(label: 'Swap', value: '${state.swapMs.toStringAsFixed(0)} ms'),
              const SizedBox(width: 22),
              TelemetryItem(label: 'Camera', value: '${state.captureFps.toStringAsFixed(0)} fps'),
              const SizedBox(width: 22),
              TelemetryItem(label: 'Dropped', value: '${state.framesDropped}'),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusMeta extends StatelessWidget {
  const _StatusMeta(this.label, this.value, {this.accent = false});
  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: const TextStyle(fontSize: 11, color: HcColors.faint, letterSpacing: 0.3)),
        Text(value, style: telemetryStyle(size: 12, color: accent ? HcColors.text : HcColors.muted)),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HcColors.accent.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: HcColors.accent),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: HcColors.accent, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
