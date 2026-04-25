import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../models/generation_mode.dart';
import '../../models/processing_state.dart';
import '../../models/render_mode.dart';
import '../../models/style_mode.dart';
import '../../models/video_info.dart';
import '../../state/clipzy_controller.dart';
import 'timeline_editor_page.dart';

enum _FlowStep {
  welcome,
  home,
  uploading,
  customize,
  processing,
  result,
  history,
}

class ClipzyHomeScreen extends StatefulWidget {
  const ClipzyHomeScreen({super.key, required this.controller});

  final ClipzyController controller;

  @override
  State<ClipzyHomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<ClipzyHomeScreen> {
  static const _prefsLoggedInKey = 'clipzy.loggedIn.v1';
  static const _prefsHistoryKey = 'clipzy.history.v1';
  static const _historyMaxItems = 24;
  static const _welcomeLine = 'Make your long videos into clips and reels fast';

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  ClipzyController get _controller => widget.controller;

  _FlowStep _step = _FlowStep.home;
  bool _sessionLoaded = false;
  bool _isLoggedIn = false;
  List<_HistoryEntry> _historyEntries = const [];

  String _typedWelcome = '';
  bool _typingForward = true;
  int _typingPauseTicks = 0;
  bool _cursorVisible = true;

  Timer? _welcomeTimer;
  Timer? _cursorTimer;

  String? _lastPersistedSignature;
  VideoPlayerController? _sourcePreviewController;
  String? _sourcePreviewPath;
  final Map<String, Future<String?>> _thumbnailFutures = {};

  List<String> get _outputPaths {
    final outputs = _controller.generatedOutputPaths;
    if (outputs.isNotEmpty) {
      return outputs;
    }
    final single = _controller.previewVideoPath;
    return single == null ? const [] : [single];
  }

  bool get _isBusy => _controller.status.isBusy;

  _FlowStep get _effectiveStep {
    if (!_isLoggedIn) {
      return _FlowStep.welcome;
    }
    return _step;
  }

  Color get _surfaceColor => const Color(0xFF050506);

  Color get _surfaceSoftColor => const Color(0xFF121418);

  Color get _primaryTextColor => const Color(0xFFF7F8FA);

  Color get _secondaryTextColor => const Color(0xFFA1A8B4);

  Color get _accentColor => const Color(0xFFE1306C);

  Color get _buttonColor => const Color(0xFF121212);

  Color get _buttonBackgroundColor => _buttonColor;

  Color get _buttonForegroundColor => Colors.white;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerUpdate);
    _startWelcomeTypingAnimation();
    unawaited(_restoreSessionAndHistory());
    unawaited(_syncSourcePreviewController());
  }

  @override
  void dispose() {
    _welcomeTimer?.cancel();
    _cursorTimer?.cancel();
    _sourcePreviewController?.dispose();
    _controller.removeListener(_onControllerUpdate);
    super.dispose();
  }

  void _startWelcomeTypingAnimation() {
    _welcomeTimer?.cancel();
    _cursorTimer?.cancel();

    _welcomeTimer = Timer.periodic(const Duration(milliseconds: 85), (_) {
      if (!mounted || _isLoggedIn) {
        return;
      }

      setState(() {
        if (_typingPauseTicks > 0) {
          _typingPauseTicks--;
          return;
        }

        if (_typingForward) {
          if (_typedWelcome.length < _welcomeLine.length) {
            _typedWelcome = _welcomeLine.substring(0, _typedWelcome.length + 1);
          } else {
            _typingForward = false;
            _typingPauseTicks = 10;
          }
        } else {
          if (_typedWelcome.isNotEmpty) {
            _typedWelcome = _typedWelcome.substring(
              0,
              _typedWelcome.length - 1,
            );
          } else {
            _typingForward = true;
            _typingPauseTicks = 5;
          }
        }
      });
    });

    _cursorTimer = Timer.periodic(const Duration(milliseconds: 430), (_) {
      if (!mounted || _isLoggedIn) {
        return;
      }
      setState(() {
        _cursorVisible = !_cursorVisible;
      });
    });
  }

  Future<void> _restoreSessionAndHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loggedIn = prefs.getBool(_prefsLoggedInKey) ?? false;
      final rawHistory = prefs.getStringList(_prefsHistoryKey) ?? const [];

      final entries =
          rawHistory
              .map((item) {
                try {
                  final decoded = jsonDecode(item);
                  if (decoded is! Map<String, dynamic>) {
                    return null;
                  }
                  return _HistoryEntry.fromJson(decoded);
                } catch (_) {
                  return null;
                }
              })
              .whereType<_HistoryEntry>()
              .toList(growable: false)
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      if (!mounted) {
        return;
      }

      setState(() {
        _isLoggedIn = loggedIn;
        _historyEntries = entries;

        if (!_isLoggedIn) {
          _step = _FlowStep.welcome;
        } else if (_outputPaths.isNotEmpty) {
          _step = _FlowStep.result;
        } else if (_controller.selectedVideo != null) {
          _step = _FlowStep.customize;
        } else {
          _step = _FlowStep.home;
        }

        _sessionLoaded = true;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _sessionLoaded = true;
        _isLoggedIn = false;
        _step = _FlowStep.welcome;
      });
    }
  }

  Future<void> _setLoggedIn(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsLoggedInKey, value);

    if (!mounted) {
      return;
    }

    setState(() {
      _isLoggedIn = value;
      if (!value) {
        _step = _FlowStep.welcome;
      } else if (_controller.selectedVideo != null) {
        _step = _FlowStep.customize;
      } else {
        _step = _FlowStep.home;
      }
    });
  }

  Future<void> _saveHistoryPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final serialized = _historyEntries
        .map((entry) => jsonEncode(entry.toJson()))
        .toList(growable: false);
    await prefs.setStringList(_prefsHistoryKey, serialized);
  }

  Future<void> _persistCurrentGenerationToHistory() async {
    final outputs = _outputPaths;
    if (outputs.isEmpty) {
      return;
    }

    final signature = outputs.join('|');
    if (_lastPersistedSignature == signature) {
      return;
    }
    _lastPersistedSignature = signature;

    final copiedPaths = <String>[];

    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final historyDir = Directory(p.join(docsDir.path, 'clipzy_history'));
      await historyDir.create(recursive: true);

      final stamp = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < outputs.length; i++) {
        final inputPath = outputs[i];
        final file = File(inputPath);
        if (!await file.exists()) {
          continue;
        }

        final ext = p.extension(inputPath).isEmpty
            ? '.mp4'
            : p.extension(inputPath);
        final copyPath = p.join(historyDir.path, '${stamp}_${i + 1}$ext');
        final copied = await file.copy(copyPath);
        copiedPaths.add(copied.path);
      }
    } catch (_) {
      copiedPaths.clear();
    }

    final historyPaths = copiedPaths.isEmpty ? outputs : copiedPaths;
    if (historyPaths.isEmpty) {
      return;
    }

    final entry = _HistoryEntry(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      createdAt: DateTime.now(),
      mode: _controller.generationMode,
      sourceLabel: _controller.selectedVideo == null
          ? 'Video'
          : p.basename(_controller.selectedVideo!.path),
      outputPaths: historyPaths,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _historyEntries = [
        entry,
        ..._historyEntries,
      ].take(_historyMaxItems).toList(growable: false);
    });

    await _saveHistoryPrefs();
  }

  void _onControllerUpdate() {
    if (!_sessionLoaded || !_isLoggedIn || !mounted) {
      return;
    }

    unawaited(_syncSourcePreviewController());

    if (_controller.status.isBusy && _step != _FlowStep.uploading) {
      _changeStep(_FlowStep.processing);
    }

    if (_controller.status.stage == ProcessingStage.done &&
        _outputPaths.isNotEmpty) {
      if (_controller.generationMode == GenerationMode.reel) {
        unawaited(_controller.prewarmTimelineEditor());
      }
      if (_step != _FlowStep.result) {
        _changeStep(_FlowStep.result);
      }
    }

    setState(() {});
  }

  void _changeStep(_FlowStep step) {
    if (!mounted) {
      return;
    }

    var targetStep = step;
    if (!_isLoggedIn && targetStep != _FlowStep.welcome) {
      targetStep = _FlowStep.welcome;
    }

    if (_step == targetStep) {
      return;
    }

    setState(() {
      _step = targetStep;
    });
  }

  Future<void> _continueWithGoogle() async {
    await _setLoggedIn(true);
  }

  Future<void> _logout() async {
    Navigator.of(context).pop();
    _controller.resetToHome();
    unawaited(_disposeSourcePreviewController());
    _lastPersistedSignature = null;
    await _setLoggedIn(false);
  }

  Future<void> _startUploadFlow(GenerationMode mode) async {
    if (!_isLoggedIn) {
      _changeStep(_FlowStep.welcome);
      return;
    }

    _controller.updateGenerationMode(mode);
    _changeStep(_FlowStep.uploading);

    await _controller.pickVideo();
    if (!mounted) {
      return;
    }

    if (_controller.selectedVideo != null) {
      _changeStep(_FlowStep.customize);
      return;
    }

    final error = _statusErrorText();
    if (error.isNotEmpty) {
      _showSnack(error);
    }
    _changeStep(_FlowStep.home);
  }

  Future<void> _openSpeedChangeTool() async {
    if (!_isLoggedIn) {
      _changeStep(_FlowStep.welcome);
      return;
    }
    if (_isBusy) {
      _showSnack('Please wait for current processing to finish first.');
      return;
    }

    _controller.updateGenerationMode(GenerationMode.reel);
    _changeStep(_FlowStep.uploading);

    await _controller.pickVideo();
    if (!mounted) {
      return;
    }

    if (_controller.selectedVideo == null) {
      final error = _statusErrorText();
      if (error.isNotEmpty) {
        _showSnack(error);
      }
      _changeStep(_FlowStep.home);
      return;
    }

    _controller.useFullVideoSelectionForTimeline();
    unawaited(_controller.prewarmTimelineEditor());
    await _openTimelineEditor();
  }

  Future<void> _openResizeAspectTool() async {
    if (!_isLoggedIn) {
      _changeStep(_FlowStep.welcome);
      return;
    }
    if (_isBusy) {
      _showSnack('Please wait for current processing to finish first.');
      return;
    }

    _controller.updateGenerationMode(GenerationMode.reel);
    _changeStep(_FlowStep.uploading);

    await _controller.pickVideo();
    if (!mounted) {
      return;
    }

    if (_controller.selectedVideo == null) {
      final error = _statusErrorText();
      if (error.isNotEmpty) {
        _showSnack(error);
      }
      _changeStep(_FlowStep.home);
      return;
    }

    final preset = await _pickResizePreset();
    if (!mounted) {
      return;
    }
    if (preset == null) {
      _changeStep(_FlowStep.home);
      return;
    }

    _lastPersistedSignature = null;
    _changeStep(_FlowStep.processing);

    final success = await _controller.exportSelectedVideoToAspect(
      targetWidth: preset.$1,
      targetHeight: preset.$2,
    );

    if (!mounted) {
      return;
    }

    if (success && _outputPaths.isNotEmpty) {
      await _persistCurrentGenerationToHistory();
      if (!mounted) {
        return;
      }
      _showSnack('Resized to ${preset.$3}.');
      _changeStep(_FlowStep.result);
      return;
    }

    final error = _statusErrorText();
    _showSnack(error.isEmpty ? 'Could not resize this video.' : error);
    _changeStep(_FlowStep.home);
  }

  Future<(int, int, String)?> _pickResizePreset() {
    return showModalBottomSheet<(int, int, String)>(
      context: context,
      backgroundColor: _surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        final presets = [
          (1080, 1920, 'Reels / Shorts (9:16)'),
          (1920, 1080, 'YouTube Video (16:9)'),
        ];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Choose output ratio',
                  style: GoogleFonts.inter(
                    color: _primaryTextColor,
                    fontWeight: FontWeight.w800,
                    fontSize: 20,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Clipzy will resize and pad your video to match the platform format.',
                  style: GoogleFonts.inter(
                    color: _secondaryTextColor,
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
                ...presets.map((preset) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: _surfaceSoftColor),
                      ),
                      tileColor: _surfaceSoftColor.withValues(alpha: 0.35),
                      title: Text(
                        preset.$3,
                        style: GoogleFonts.inter(
                          color: _primaryTextColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        '${preset.$1} x ${preset.$2}',
                        style: GoogleFonts.inter(
                          color: _secondaryTextColor,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: _secondaryTextColor,
                      ),
                      onTap: () => Navigator.of(context).pop(preset),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _uploadAnotherVideo() async {
    await _controller.pickVideo();
    if (!mounted) {
      return;
    }

    if (_controller.selectedVideo != null) {
      _changeStep(_FlowStep.customize);
      return;
    }

    final error = _statusErrorText();
    if (error.isNotEmpty) {
      _showSnack(error);
    }
  }

  Future<void> _generate({bool fromEditedTimeline = false}) async {
    if (_controller.selectedVideo == null) {
      _showSnack('Choose a video first.');
      return;
    }

    if (!fromEditedTimeline) {
      _lastPersistedSignature = null;
    }

    _changeStep(_FlowStep.processing);

    await _controller.startSmartReel(
      preferSmoothTransitions: fromEditedTimeline,
    );
    if (!mounted) {
      return;
    }

    final success =
        _controller.status.stage == ProcessingStage.done &&
        _outputPaths.isNotEmpty;

    if (success) {
      if (!fromEditedTimeline) {
        await _persistCurrentGenerationToHistory();
      }
      if (_controller.generationMode == GenerationMode.reel) {
        unawaited(_controller.prewarmTimelineEditor());
      }
      if (!mounted) {
        return;
      }
      _changeStep(_FlowStep.result);
      return;
    }

    final error = _statusErrorText();
    _showSnack(
      error.isEmpty
          ? (fromEditedTimeline
                ? 'Could not apply timeline edits.'
                : 'Could not generate clips.')
          : error,
    );
    _changeStep(fromEditedTimeline ? _FlowStep.result : _FlowStep.customize);
  }

  Future<void> _saveToGallery() async {
    try {
      await _controller.savePreviewToGallery();
      if (!mounted) {
        return;
      }
      _showSnack('Saved to gallery.');
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showSnack('Unable to save right now.');
    }
  }

  Future<void> _shareOutputs() async {
    try {
      await _controller.sharePreview();
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showSnack('Unable to share right now.');
    }
  }

  void _goHome() {
    _controller.resetToHome();
    unawaited(_disposeSourcePreviewController());
    _lastPersistedSignature = null;
    _changeStep(_FlowStep.home);
  }

  Future<void> _openTimelineEditor() async {
    if (_controller.selectedVideo == null || _isBusy) {
      return;
    }

    unawaited(_controller.prewarmTimelineEditor());

    final didApply =
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) =>
                TimelineEditorPage(controller: _controller, isDarkMode: true),
          ),
        ) ??
        false;

    if (didApply) {
      _showSnack('Applying timeline changes...');
      await _generate(fromEditedTimeline: true);
    }

    if (!mounted) {
      return;
    }

    setState(() {});
  }

  Future<void> _syncSourcePreviewController() async {
    final videoPath = _controller.selectedVideo?.path;
    if (videoPath == _sourcePreviewPath) {
      return;
    }

    await _disposeSourcePreviewController();
    if (videoPath == null) {
      return;
    }

    final controller = VideoPlayerController.file(File(videoPath));

    try {
      await controller.initialize();
      await controller.setLooping(true);

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _sourcePreviewController = controller;
        _sourcePreviewPath = videoPath;
      });
    } catch (_) {
      await controller.dispose();
    }
  }

  Future<void> _disposeSourcePreviewController() async {
    final controller = _sourcePreviewController;
    _sourcePreviewController = null;
    _sourcePreviewPath = null;

    if (controller != null) {
      await controller.dispose();
    }
  }

  Future<void> _toggleSourcePreviewPlayback() async {
    final controller = _sourcePreviewController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }

    if (!mounted) {
      return;
    }
    setState(() {});
  }

  Future<void> _regenerate() async {
    if (_controller.selectedVideo == null) {
      _showSnack('No source video loaded.');
      return;
    }
    await _generate();
  }

  void _openHistory() {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
    _changeStep(_FlowStep.history);
  }

  void _openHomeFromDrawer() {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
    _changeStep(_FlowStep.home);
  }

  Future<void> _openVideoPreview(String path, String title) async {
    final file = File(path);
    if (!await file.exists()) {
      if (!mounted) {
        return;
      }
      _showSnack('Video file is no longer available.');
      return;
    }

    if (!mounted) {
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _VideoPreviewSheet(
          filePath: path,
          title: title,
          primaryTextColor: _primaryTextColor,
          secondaryTextColor: _secondaryTextColor,
          buttonBackgroundColor: _buttonBackgroundColor,
          buttonForegroundColor: _buttonForegroundColor,
          accentColor: _accentColor,
        );
      },
    );
  }

  Future<String?> _thumbnailFutureFor(String videoPath) {
    if (!File(videoPath).existsSync()) {
      return Future<String?>.value(null);
    }

    final cached = _thumbnailFutures[videoPath];
    if (cached != null) {
      return cached;
    }

    final future = _controller.getPreviewThumbnail(videoPath).then((value) {
      if (value == null) {
        _thumbnailFutures.remove(videoPath);
      }
      return value;
    });

    _thumbnailFutures[videoPath] = future;
    return future;
  }

  Future<void> _editHistoryVideo(String videoPath) async {
    if (_isBusy) {
      _showSnack('Please wait for processing to finish first.');
      return;
    }

    final file = File(videoPath);
    if (!await file.exists()) {
      if (!mounted) {
        return;
      }
      _showSnack('Video file is no longer available.');
      return;
    }

    await _controller.loadVideoFromPath(videoPath, mode: GenerationMode.reel);
    if (!mounted) {
      return;
    }

    if (_controller.selectedVideo?.path != videoPath) {
      final error = _statusErrorText();
      _showSnack(
        error.isEmpty ? 'Unable to open this clip for editing.' : error,
      );
      return;
    }

    unawaited(_controller.prewarmTimelineEditor());
    _showSnack('Clip loaded. Opening timeline editor...');
    await _openTimelineEditor();
  }

  Widget _buildPreviewThumbnail({required String path}) {
    final exists = File(path).existsSync();
    if (!exists) {
      return Container(
        color: _surfaceSoftColor,
        alignment: Alignment.center,
        child: Icon(Icons.block_rounded, color: _secondaryTextColor, size: 22),
      );
    }

    return FutureBuilder<String?>(
      future: _thumbnailFutureFor(path),
      builder: (context, snapshot) {
        final thumbPath = snapshot.data;
        if (thumbPath != null && File(thumbPath).existsSync()) {
          return Stack(
            fit: StackFit.expand,
            children: [
              Image.file(File(thumbPath), fit: BoxFit.cover),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.32),
                    ],
                  ),
                ),
              ),
              Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.42),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
            ],
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return Container(
            color: _surfaceSoftColor,
            alignment: Alignment.center,
            child: CupertinoActivityIndicator(color: _accentColor, radius: 10),
          );
        }

        return Container(
          color: _surfaceSoftColor,
          alignment: Alignment.center,
          child: Icon(
            Icons.play_circle_fill_rounded,
            color: _primaryTextColor,
            size: 26,
          ),
        );
      },
    );
  }

  String _statusErrorText() {
    final error = _controller.status.error;
    if (error != null && error.trim().isNotEmpty) {
      return error.trim();
    }

    final message = _controller.status.message.trim();
    if (message.isEmpty ||
        message.toLowerCase().contains('ready') ||
        message.toLowerCase().contains('video loaded')) {
      return '';
    }
    return message;
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_sessionLoaded) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: _buildGradientBackdrop(
          child: const Center(child: CupertinoActivityIndicator(radius: 14)),
        ),
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
      drawer: _isLoggedIn ? _buildAppDrawer() : null,
      body: _buildGradientBackdrop(
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: _buildCurrentStep(_effectiveStep),
          ),
        ),
      ),
    );
  }

  Widget _buildGradientBackdrop({required Widget child}) {
    const gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF000000), Color(0xFF030407), Color(0xFF000000)],
    );

    return Container(
      decoration: BoxDecoration(gradient: gradient),
      child: Stack(
        children: [
          Positioned(
            right: -80,
            top: -70,
            child: _buildGlowCircle(
              const Color(0xFFE1306C).withValues(alpha: 0.11),
              240,
            ),
          ),
          Positioned(
            left: -100,
            bottom: -120,
            child: _buildGlowCircle(
              const Color(0xFFFF89B5).withValues(alpha: 0.07),
              280,
            ),
          ),
          child,
        ],
      ),
    );
  }

  Widget _buildGlowCircle(Color color, double size) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, Colors.transparent],
            stops: const [0.0, 1.0],
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentStep(_FlowStep step) {
    return switch (step) {
      _FlowStep.welcome => _buildWelcomeStep(),
      _FlowStep.home => _buildHomeStep(),
      _FlowStep.uploading => _buildUploadingStep(),
      _FlowStep.customize => _buildCustomizeStep(),
      _FlowStep.processing => _buildProcessingStep(),
      _FlowStep.result => _buildResultStep(),
      _FlowStep.history => _buildHistoryStep(),
    };
  }

  Widget _buildWelcomeStep() {
    return Padding(
      key: const ValueKey('welcome-step'),
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          Text(
            'Clipzy',
            textAlign: TextAlign.center,
            style: GoogleFonts.grandHotel(
              fontSize: 66,
              color: _accentColor,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            decoration: BoxDecoration(
              color: _surfaceColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _surfaceSoftColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 22,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _typedWelcome,
                    style: GoogleFonts.inter(
                      color: _primaryTextColor,
                      fontSize: 20,
                      height: 1.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(
                    text: _cursorVisible ? '|' : ' ',
                    style: GoogleFonts.inter(
                      color: _accentColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: CupertinoButton(
              onPressed: _continueWithGoogle,
              color: _buttonBackgroundColor,
              borderRadius: BorderRadius.circular(14),
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    height: 22,
                    width: 22,
                    decoration: BoxDecoration(
                      color: _buttonForegroundColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'G',
                      style: GoogleFonts.inter(
                        color: _buttonForegroundColor,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Continue with Google',
                    style: GoogleFonts.inter(
                      color: _buttonForegroundColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeStep() {
    return ListView(
      key: const ValueKey('home-step'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                gradient: LinearGradient(
                  colors: [
                    _accentColor.withValues(alpha: 0.88),
                    _accentColor.withValues(alpha: 0.58),
                  ],
                ),
              ),
              child: const Icon(
                Icons.smart_display_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Clipzy',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.grandHotel(
                  fontSize: 54,
                  color: _primaryTextColor,
                  fontWeight: FontWeight.w500,
                  height: 0.9,
                ),
              ),
            ),
            const SizedBox(width: 8),
            CupertinoButton(
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              padding: const EdgeInsets.all(8),
              minSize: 0,
              borderRadius: BorderRadius.circular(999),
              color: _surfaceSoftColor,
              child: Icon(
                Icons.menu_rounded,
                color: _primaryTextColor,
                size: 21,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text.rich(
          TextSpan(
            style: GoogleFonts.sora(
              color: _primaryTextColor,
              fontSize: 34,
              height: 1.05,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.0,
            ),
            children: [
              const TextSpan(text: 'Create stunning\n'),
              TextSpan(
                text: 'short videos, instantly',
                style: TextStyle(color: _accentColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'AI finds the best moments, then you edit and export.',
          style: GoogleFonts.inter(
            color: _secondaryTextColor,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 390;
            if (compact) {
              return Column(
                children: [
                  _buildHomeHeroCard(
                    mode: GenerationMode.viralClips,
                    title: 'Make 3 Viral Clips',
                    subtitle: 'Find your top moments',
                    icon: Icons.auto_awesome_motion_rounded,
                    featured: true,
                  ),
                  const SizedBox(height: 10),
                  _buildHomeHeroCard(
                    mode: GenerationMode.reel,
                    title: 'Create Unified Reel',
                    subtitle: 'Combine all highlights',
                    icon: Icons.movie_creation_outlined,
                    featured: false,
                  ),
                ],
              );
            }

            return Row(
              children: [
                Expanded(
                  child: _buildHomeHeroCard(
                    mode: GenerationMode.viralClips,
                    title: 'Make 3 Viral Clips',
                    subtitle: 'Find your top moments',
                    icon: Icons.auto_awesome_motion_rounded,
                    featured: true,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildHomeHeroCard(
                    mode: GenerationMode.reel,
                    title: 'Create Unified Reel',
                    subtitle: 'Combine all highlights',
                    icon: Icons.movie_creation_outlined,
                    featured: false,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Text(
          'Quick Tools',
          style: GoogleFonts.inter(
            color: _primaryTextColor,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 390;
            final speedTool = _buildQuickToolCard(
              title: 'Change Video Speed',
              subtitle: 'Upload then adjust speed with timeline controls',
              icon: Icons.speed_rounded,
              onTap: _openSpeedChangeTool,
            );
            final resizeTool = _buildQuickToolCard(
              title: 'Resize for Platform',
              subtitle: 'Export to Reels/Shorts (9:16) or YouTube (16:9)',
              icon: Icons.aspect_ratio_rounded,
              onTap: _openResizeAspectTool,
            );

            if (compact) {
              return Column(
                children: [speedTool, const SizedBox(height: 10), resizeTool],
              );
            }

            return Row(
              children: [
                Expanded(child: speedTool),
                const SizedBox(width: 10),
                Expanded(child: resizeTool),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _openHistory,
            icon: const Icon(Icons.history_rounded, size: 18),
            label: Text(
              'Open History',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: _primaryTextColor,
              side: BorderSide(color: _surfaceSoftColor),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHomeHeroCard({
    required GenerationMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool featured,
  }) {
    final enabled = !_isBusy;

    return Opacity(
      opacity: enabled ? 1 : 0.66,
      child: GestureDetector(
        onTap: enabled ? () => _startUploadFlow(mode) : null,
        child: Container(
          height: 184,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: featured
                  ? _accentColor.withValues(alpha: 0.42)
                  : _surfaceSoftColor,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: featured
                  ? [
                      _accentColor.withValues(alpha: 0.78),
                      _accentColor.withValues(alpha: 0.42),
                    ]
                  : [
                      _surfaceColor.withValues(alpha: 0.95),
                      _surfaceSoftColor.withValues(alpha: 0.78),
                    ],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 22,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: featured
                      ? Colors.white.withValues(alpha: 0.24)
                      : _accentColor.withValues(alpha: 0.16),
                ),
                child: Icon(
                  icon,
                  color: featured ? Colors.white : _accentColor,
                  size: 28,
                ),
              ),
              const Spacer(),
              Text(
                title,
                style: GoogleFonts.sora(
                  color: featured ? Colors.white : _primaryTextColor,
                  fontWeight: FontWeight.w800,
                  fontSize: 22,
                  height: 1.1,
                  letterSpacing: -0.7,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        color: featured
                            ? Colors.white.withValues(alpha: 0.84)
                            : _secondaryTextColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: featured
                          ? Colors.white.withValues(alpha: 0.88)
                          : _surfaceColor.withValues(alpha: 0.8),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      color: featured ? _accentColor : _primaryTextColor,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickToolCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final enabled = !_isBusy;

    return Opacity(
      opacity: enabled ? 1 : 0.62,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _surfaceSoftColor),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: _accentColor, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: _primaryTextColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: _secondaryTextColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUploadingStep() {
    return Center(
      key: const ValueKey('uploading-step'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoActivityIndicator(color: _accentColor, radius: 14),
          const SizedBox(height: 18),
          Text(
            'Reading your video...',
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomizeStep() {
    final video = _controller.selectedVideo;
    if (video == null) {
      return _buildEmptyState('Upload a video to continue.');
    }

    final isReel = _controller.generationMode == GenerationMode.reel;

    return ListView(
      key: const ValueKey('customize-step'),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      children: [
        _buildStepHeader(
          title: isReel ? 'Customize Reel' : 'Customize Viral Clips',
          showBack: true,
          onBack: _goHome,
          showUploadAgain: true,
        ),
        const SizedBox(height: 14),
        _buildSourceVideoCard(video, isReel: isReel),
        const SizedBox(height: 14),
        if (isReel) ...[
          _buildSelectionButtonsSection<StyleMode>(
            title: 'Style',
            options: StyleMode.values,
            selected: _controller.styleMode,
            labelBuilder: (item) => item.label,
            subtitleBuilder: (item) => item.description,
            iconBuilder: (item) {
              return switch (item) {
                StyleMode.fast => Icons.flash_on_rounded,
                StyleMode.cinematic => Icons.movie_filter_rounded,
                StyleMode.viral => Icons.trending_up_rounded,
              };
            },
            onSelected: _controller.updateStyleMode,
          ),
          const SizedBox(height: 14),
          _buildSelectionButtonsSection<RenderMode>(
            title: 'Render',
            options: RenderMode.values,
            selected: _controller.renderMode,
            labelBuilder: (item) => item.label,
            subtitleBuilder: (item) => item.description,
            iconBuilder: (item) {
              return switch (item) {
                RenderMode.fast => Icons.speed_rounded,
                RenderMode.quality => Icons.high_quality_rounded,
              };
            },
            onSelected: _controller.updateRenderMode,
          ),
        ] else ...[
          _buildViralInfoCard(video.duration),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: CupertinoButton(
            onPressed: _isBusy ? null : _generate,
            color: _buttonBackgroundColor,
            borderRadius: BorderRadius.circular(14),
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              _controller.generationMode.actionLabel,
              style: GoogleFonts.inter(
                color: _buttonForegroundColor,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectionButtonsSection<T>({
    required String title,
    required List<T> options,
    required T selected,
    required String Function(T) labelBuilder,
    required String Function(T) subtitleBuilder,
    required IconData Function(T) iconBuilder,
    required ValueChanged<T> onSelected,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: _surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _surfaceSoftColor),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ...options.map((option) {
            final isSelected = option == selected;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => onSelected(option),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: isSelected
                        ? _accentColor.withValues(alpha: 0.12)
                        : _surfaceSoftColor.withValues(alpha: 0.55),
                    border: Border.all(
                      color: isSelected ? _accentColor : Colors.transparent,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        height: 34,
                        width: 34,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? _accentColor.withValues(alpha: 0.18)
                              : _surfaceColor,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          iconBuilder(option),
                          color: isSelected
                              ? _accentColor
                              : _secondaryTextColor,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              labelBuilder(option),
                              style: GoogleFonts.inter(
                                color: _primaryTextColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitleBuilder(option),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                color: _secondaryTextColor,
                                fontWeight: FontWeight.w500,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        isSelected
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: isSelected ? _accentColor : _secondaryTextColor,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildProcessingStep() {
    final progress = _controller.status.progress.clamp(0.0, 1.0);

    return Center(
      key: const ValueKey('processing-step'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          decoration: BoxDecoration(
            color: _surfaceColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _surfaceSoftColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CupertinoActivityIndicator(color: _accentColor, radius: 16),
              const SizedBox(height: 18),
              Text(
                'Creating your clips',
                style: GoogleFonts.inter(
                  color: _primaryTextColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _controller.status.message,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  color: _secondaryTextColor,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 8,
                  value: progress,
                  backgroundColor: _surfaceSoftColor,
                  color: _accentColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${(progress * 100).toStringAsFixed(0)}%',
                style: GoogleFonts.inter(
                  color: _secondaryTextColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultStep() {
    final outputs = _outputPaths;
    if (outputs.isEmpty) {
      return _buildEmptyState('No generated videos yet.');
    }

    return ListView(
      key: const ValueKey('result-step'),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
      children: [
        _buildStepHeader(
          title: _controller.generationMode == GenerationMode.reel
              ? 'Your Reel'
              : 'Your Viral Clips',
          showBack: true,
          onBack: () => _changeStep(_FlowStep.customize),
        ),
        const SizedBox(height: 14),
        _buildTileGrid(
          paths: outputs,
          onTap: (index) => _openVideoPreview(
            outputs[index],
            _controller.generationMode == GenerationMode.reel
                ? 'Reel Preview'
                : 'Clip ${index + 1}',
          ),
        ),
        const SizedBox(height: 16),
        _buildResultActions(),
      ],
    );
  }

  Widget _buildTileGrid({
    required List<String> paths,
    required void Function(int index) onTap,
  }) {
    final width = MediaQuery.of(context).size.width;
    final crossAxisCount = width >= 420 ? 3 : 2;

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 0.76,
      ),
      itemCount: paths.length,
      itemBuilder: (context, index) {
        final path = paths[index];
        final exists = File(path).existsSync();

        return GestureDetector(
          onTap: exists ? () => onTap(index) : null,
          child: Container(
            decoration: BoxDecoration(
              color: _surfaceColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _surfaceSoftColor),
            ),
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _buildPreviewThumbnail(path: path),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  paths.length == 1 ? 'Video' : 'Clip ${index + 1}',
                  style: GoogleFonts.inter(
                    color: _primaryTextColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  exists ? 'Tap to preview' : 'Unavailable',
                  style: GoogleFonts.inter(
                    color: _secondaryTextColor,
                    fontWeight: FontWeight.w500,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildResultActions() {
    final isReel = _controller.generationMode == GenerationMode.reel;

    return Column(
      children: [
        if (isReel) ...[
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isBusy ? null : _openTimelineEditor,
              style: OutlinedButton.styleFrom(
                foregroundColor: _primaryTextColor,
                side: BorderSide(color: _surfaceSoftColor),
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _controller.isPreparingEditor
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CupertinoActivityIndicator(
                        color: _primaryTextColor,
                        radius: 7,
                      ),
                    )
                  : const Icon(Icons.edit_rounded, size: 18),
              label: Text(
                'Edit Timeline',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saveToGallery,
            style: FilledButton.styleFrom(
              backgroundColor: _buttonBackgroundColor,
              foregroundColor: _buttonForegroundColor,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              _controller.generationMode == GenerationMode.reel
                  ? 'Save Reel'
                  : 'Save Clips',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _shareOutputs,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _primaryTextColor,
                  side: BorderSide(color: _surfaceSoftColor),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Share',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: _regenerate,
                style: FilledButton.styleFrom(
                  backgroundColor: _buttonBackgroundColor,
                  foregroundColor: _buttonForegroundColor,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  _controller.generationMode == GenerationMode.reel
                      ? 'Regenerate'
                      : 'Regenerate',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _goHome,
            style: OutlinedButton.styleFrom(
              foregroundColor: _primaryTextColor,
              side: BorderSide(color: _surfaceSoftColor),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'Back to Home',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryStep() {
    return ListView(
      key: const ValueKey('history-step'),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
      children: [
        _buildStepHeader(
          title: 'History',
          showBack: true,
          onBack: () => _changeStep(_FlowStep.home),
          showMenu: true,
          onMenu: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        const SizedBox(height: 12),
        if (_historyEntries.isEmpty)
          _buildEmptyState('No previous generations yet.')
        else
          ..._historyEntries.map(_buildHistoryEntryCard),
      ],
    );
  }

  Widget _buildHistoryEntryCard(_HistoryEntry entry) {
    String? editablePath;
    for (final path in entry.outputPaths) {
      if (File(path).existsSync()) {
        editablePath = path;
        break;
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: _surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _surfaceSoftColor),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  entry.modeLabel,
                  style: GoogleFonts.inter(
                    color: _accentColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                _formatTimestamp(entry.createdAt),
                style: GoogleFonts.inter(
                  color: _secondaryTextColor,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            entry.sourceLabel,
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (editablePath != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _isBusy
                    ? null
                    : () => _editHistoryVideo(editablePath!),
                icon: const Icon(Icons.edit_rounded, size: 17),
                label: Text(
                  'Edit From History',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _primaryTextColor,
                  side: BorderSide(color: _surfaceSoftColor),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(entry.outputPaths.length, (index) {
                final path = entry.outputPaths[index];
                final exists = File(path).existsSync();
                return Padding(
                  padding: EdgeInsets.only(
                    right: index == entry.outputPaths.length - 1 ? 0 : 8,
                  ),
                  child: Container(
                    width: 118,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: _surfaceSoftColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: exists
                            ? _accentColor.withValues(alpha: 0.22)
                            : _surfaceSoftColor,
                      ),
                    ),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: exists
                              ? () => _openVideoPreview(
                                  path,
                                  '${entry.modeLabel} ${index + 1}',
                                )
                              : null,
                          child: SizedBox(
                            height: 78,
                            width: double.infinity,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: _buildPreviewThumbnail(path: path),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Clip ${index + 1}',
                                style: GoogleFonts.inter(
                                  color: _primaryTextColor,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 4),
                            GestureDetector(
                              onTap: exists
                                  ? () => _editHistoryVideo(path)
                                  : null,
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: exists
                                      ? _accentColor.withValues(alpha: 0.12)
                                      : _surfaceColor,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.edit_rounded,
                                  size: 13,
                                  color: exists
                                      ? _accentColor
                                      : _secondaryTextColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepHeader({
    required String title,
    bool showBack = false,
    VoidCallback? onBack,
    bool showUploadAgain = false,
    bool showMenu = false,
    VoidCallback? onMenu,
  }) {
    return Row(
      children: [
        if (showBack)
          IconButton(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
            color: _primaryTextColor,
            tooltip: 'Back',
          ),
        if (showBack) const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontSize: 24,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (showUploadAgain)
          TextButton.icon(
            onPressed: _uploadAnotherVideo,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: Text(
              'Upload Again',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
            style: TextButton.styleFrom(foregroundColor: _buttonColor),
          ),
        if (showMenu)
          IconButton(
            onPressed: onMenu,
            icon: const Icon(Icons.menu_rounded),
            color: _primaryTextColor,
            tooltip: 'Open menu',
          ),
      ],
    );
  }

  Widget _buildSourceVideoCard(VideoInfo video, {required bool isReel}) {
    final previewController = _sourcePreviewController;
    final hasPreview =
        previewController != null &&
        previewController.value.isInitialized &&
        _sourcePreviewPath == video.path;

    return Container(
      decoration: BoxDecoration(
        color: _surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _surfaceSoftColor),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Source Video',
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: hasPreview
                  ? (previewController.value.aspectRatio == 0
                        ? 9 / 16
                        : previewController.value.aspectRatio)
                  : 9 / 16,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasPreview)
                    VideoPlayer(previewController)
                  else
                    Container(
                      color: _surfaceSoftColor,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.video_collection_rounded,
                        color: _secondaryTextColor,
                        size: 28,
                      ),
                    ),
                  if (hasPreview)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: CupertinoButton(
                        onPressed: _toggleSourcePreviewPlayback,
                        padding: const EdgeInsets.all(8),
                        color: _buttonBackgroundColor,
                        borderRadius: BorderRadius.circular(999),
                        minSize: 0,
                        child: Icon(
                          previewController.value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                          color: _buttonForegroundColor,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          _buildInfoRow('Duration', _formatDuration(video.duration)),
          _buildInfoRow('Resolution', '${video.width} x ${video.height}'),
          if (isReel)
            _buildInfoRow(
              'Edited Segments',
              '${(_controller.timelineState?.segments.length ?? _controller.selectedSegments.length)}',
            ),
          if (isReel)
            _buildInfoRow(
              'Export Speed',
              '${_controller.exportSpeed.toStringAsFixed(2)}x',
            ),
        ],
      ),
    );
  }

  Widget _buildViralInfoCard(Duration sourceDuration) {
    final oneThird = sourceDuration.inMilliseconds ~/ 3;
    final capped = oneThird > 90000 ? 90000 : oneThird;
    final clipDuration = Duration(milliseconds: capped < 1000 ? 1000 : capped);

    return Container(
      decoration: BoxDecoration(
        color: _surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _surfaceSoftColor),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Viral Mode',
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          _buildInfoRow('Outputs', '3 clips'),
          _buildInfoRow('Clip Length', '${clipDuration.inSeconds}s each'),
          _buildInfoRow('Transitions', 'Off'),
        ],
      ),
    );
  }

  Widget _buildAppDrawer() {
    return Drawer(
      backgroundColor: _surfaceColor,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Text(
                    'Clipzy',
                    style: GoogleFonts.grandHotel(
                      color: _accentColor,
                      fontSize: 40,
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.home_rounded),
              title: Text(
                'Home',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
              onTap: _openHomeFromDrawer,
            ),
            ListTile(
              leading: const Icon(Icons.history_rounded),
              title: Text(
                'History',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
              onTap: _openHistory,
            ),
            const Spacer(),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: Text(
                'Log Out',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
              onTap: _logout,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                color: _secondaryTextColor,
                fontWeight: FontWeight.w500,
                fontSize: 12,
              ),
            ),
          ),
          Text(
            value,
            style: GoogleFonts.inter(
              color: _primaryTextColor,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _surfaceSoftColor),
      ),
      child: Center(
        child: Text(
          message,
          style: GoogleFonts.inter(
            color: _secondaryTextColor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final total = duration.inSeconds;
    final minutes = (total ~/ 60).toString().padLeft(2, '0');
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  String _formatTimestamp(DateTime time) {
    final now = DateTime.now();
    final local = time.toLocal();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday =
        local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day;

    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');

    if (sameDay) {
      return 'Today $hh:$mm';
    }
    if (isYesterday) {
      return 'Yesterday $hh:$mm';
    }
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$month/$day $hh:$mm';
  }
}

class _HistoryEntry {
  const _HistoryEntry({
    required this.id,
    required this.createdAt,
    required this.mode,
    required this.sourceLabel,
    required this.outputPaths,
  });

  final String id;
  final DateTime createdAt;
  final GenerationMode mode;
  final String sourceLabel;
  final List<String> outputPaths;

  String get modeLabel => mode == GenerationMode.reel ? 'Reel' : 'Viral';

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'createdAt': createdAt.toIso8601String(),
      'mode': mode.name,
      'sourceLabel': sourceLabel,
      'outputPaths': outputPaths,
    };
  }

  static _HistoryEntry fromJson(Map<String, dynamic> json) {
    final rawMode = json['mode']?.toString();
    final mode = GenerationMode.values.firstWhere(
      (item) => item.name == rawMode,
      orElse: () => GenerationMode.reel,
    );

    final outputPaths = (json['outputPaths'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);

    final createdAtRaw = json['createdAt']?.toString();
    final createdAt = createdAtRaw == null
        ? DateTime.now()
        : DateTime.tryParse(createdAtRaw) ?? DateTime.now();

    return _HistoryEntry(
      id:
          json['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      createdAt: createdAt,
      mode: mode,
      sourceLabel: json['sourceLabel']?.toString() ?? 'Video',
      outputPaths: outputPaths,
    );
  }
}

class _VideoPreviewSheet extends StatefulWidget {
  const _VideoPreviewSheet({
    required this.filePath,
    required this.title,
    required this.primaryTextColor,
    required this.secondaryTextColor,
    required this.buttonBackgroundColor,
    required this.buttonForegroundColor,
    required this.accentColor,
  });

  final String filePath;
  final String title;
  final Color primaryTextColor;
  final Color secondaryTextColor;
  final Color buttonBackgroundColor;
  final Color buttonForegroundColor;
  final Color accentColor;

  @override
  State<_VideoPreviewSheet> createState() => _VideoPreviewSheetState();
}

class _VideoPreviewSheetState extends State<_VideoPreviewSheet> {
  VideoPlayerController? _controller;
  Duration _position = Duration.zero;
  Timer? _positionTimer;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void dispose() {
    _positionTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    final controller = VideoPlayerController.file(File(widget.filePath));

    try {
      await controller.initialize();
      await controller.setLooping(true);

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
      });

      _positionTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted ||
            _controller == null ||
            !_controller!.value.isInitialized) {
          return;
        }
        final next = _controller!.value.position;
        if (next != _position) {
          setState(() {
            _position = next;
          });
        }
      });
    } catch (_) {
      await controller.dispose();
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
    }
  }

  Future<void> _togglePlayPause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _position = controller.value.position;
    });
  }

  Future<void> _seekTo(Duration target) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    await controller.seekTo(target);

    if (!mounted) {
      return;
    }
    setState(() {
      _position = target;
    });
  }

  Future<void> _jumpBySeconds(int seconds) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    final total = controller.value.duration;
    final target = controller.value.position + Duration(seconds: seconds);

    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > total ? total : target);
    await _seekTo(clamped);
  }

  String _formatDuration(Duration duration) {
    final total = duration.inSeconds;
    final minutes = (total ~/ 60).toString().padLeft(2, '0');
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF000000),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                height: 4,
                width: 54,
                decoration: BoxDecoration(
                  color: widget.secondaryTextColor.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: GoogleFonts.inter(
                      color: widget.primaryTextColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                  color: widget.primaryTextColor,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: controller == null || !controller.value.isInitialized
                  ? Center(
                      child: CupertinoActivityIndicator(
                        color: widget.accentColor,
                        radius: 14,
                      ),
                    )
                  : Column(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: AspectRatio(
                              aspectRatio: controller.value.aspectRatio == 0
                                  ? 9 / 16
                                  : controller.value.aspectRatio,
                              child: VideoPlayer(controller),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Slider(
                          activeColor: widget.accentColor,
                          inactiveColor: widget.secondaryTextColor.withValues(
                            alpha: 0.2,
                          ),
                          value: controller.value.duration.inMilliseconds == 0
                              ? 0
                              : _position.inMilliseconds.toDouble().clamp(
                                  0,
                                  controller.value.duration.inMilliseconds
                                      .toDouble(),
                                ),
                          max: controller.value.duration.inMilliseconds == 0
                              ? 1
                              : controller.value.duration.inMilliseconds
                                    .toDouble(),
                          onChanged:
                              controller.value.duration.inMilliseconds == 0
                              ? null
                              : (value) => _seekTo(
                                  Duration(milliseconds: value.round()),
                                ),
                        ),
                        Row(
                          children: [
                            Text(
                              _formatDuration(_position),
                              style: GoogleFonts.inter(
                                color: widget.secondaryTextColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              _formatDuration(controller.value.duration),
                              style: GoogleFonts.inter(
                                color: widget.secondaryTextColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: () => _jumpBySeconds(-5),
                              icon: const Icon(Icons.replay_5_rounded),
                              color: widget.primaryTextColor,
                            ),
                            const SizedBox(width: 10),
                            CupertinoButton(
                              onPressed: _togglePlayPause,
                              color: widget.buttonBackgroundColor,
                              borderRadius: BorderRadius.circular(999),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 10,
                              ),
                              child: Icon(
                                controller.value.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: widget.buttonForegroundColor,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 10),
                            IconButton(
                              onPressed: () => _jumpBySeconds(5),
                              icon: const Icon(Icons.forward_5_rounded),
                              color: widget.primaryTextColor,
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
