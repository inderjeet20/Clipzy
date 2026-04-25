import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:video_player/video_player.dart';

import '../../models/timeline_state.dart';
import '../../state/clipzy_controller.dart';

class TimelineEditorPage extends StatefulWidget {
  const TimelineEditorPage({
    super.key,
    required this.controller,
    required this.isDarkMode,
  });

  final ClipzyController controller;
  final bool isDarkMode;

  @override
  State<TimelineEditorPage> createState() => _TimelineEditorPageState();
}

class _TimelineEditorPageState extends State<TimelineEditorPage> {
  static const double _pixelsPerSecond = 64;
  static const double _minSegmentDuration = 1.5;
  static const double _defaultSegmentDuration = 3.0;

  TimelineState? _timelineState;
  List<String> _thumbnails = const [];
  double _thumbnailStepSeconds = 1.0;
  String? _error;
  bool _isLoading = true;
  bool _isApplying = false;
  int _selectedSegmentIndex = -1;
  double _speed = 1.0;
  final List<_EditorUndoSnapshot> _undoStack = [];
  int? _leftTrimUndoIndex;
  int? _rightTrimUndoIndex;

  VideoPlayerController? _previewController;
  Timer? _positionTimer;
  int _lastPreviewPositionMs = -1;
  bool _lastPreviewIsPlaying = false;

  bool get _isDark => widget.isDarkMode;

  Color get _backgroundColor =>
      _isDark ? const Color(0xFF000000) : const Color(0xFFF8FAFC);
  Color get _surfaceColor => _isDark ? const Color(0xFF0A0C10) : Colors.white;
  Color get _surfaceSoftColor =>
      _isDark ? const Color(0xFF141923) : const Color(0xFFF2F5F8);
  Color get _surfaceOutlineColor =>
      _isDark ? const Color(0xFF1E2532) : const Color(0xFFE4E8EF);
  Color get _primaryTextColor =>
      _isDark ? const Color(0xFFF7F9FD) : const Color(0xFF121723);
  Color get _secondaryTextColor =>
      _isDark ? const Color(0xFF9EA9BA) : const Color(0xFF586171);
  Color get _trackAccentColor => const Color(0xFF2D73FF);
  Color get _buttonBackgroundColor =>
      _isDark ? Colors.white : const Color(0xFF121212);
  Color get _buttonForegroundColor => _isDark ? Colors.black : Colors.white;

  double get _currentPreviewSeconds {
    final controller = _previewController;
    if (controller == null || !controller.value.isInitialized) {
      return 0.0;
    }
    return controller.value.position.inMilliseconds / 1000.0;
  }

  @override
  void initState() {
    super.initState();
    _speed = widget.controller.exportSpeed;
    unawaited(_prepare());
  }

  @override
  void dispose() {
    _positionTimer?.cancel();
    _previewController?.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    try {
      await widget.controller.prepareTimelineEditor();

      final video = widget.controller.selectedVideo;
      final timelineState = widget.controller.timelineState;
      final thumbs = widget.controller.timelineThumbnails;
      final thumbnailStepSeconds =
          widget.controller.timelineThumbnailStepSeconds;

      if (video == null || timelineState == null) {
        if (!mounted) {
          return;
        }
        setState(() {
          _error = 'Unable to initialize timeline editor.';
          _isLoading = false;
        });
        return;
      }

      final previewController = VideoPlayerController.file(File(video.path));
      await previewController.initialize();
      await previewController.setLooping(true);

      if (!mounted) {
        await previewController.dispose();
        return;
      }

      _previewController?.dispose();
      _previewController = previewController;
      _lastPreviewPositionMs = -1;
      _lastPreviewIsPlaying = false;

      _positionTimer?.cancel();
      _positionTimer = Timer.periodic(const Duration(milliseconds: 220), (_) {
        if (!mounted || _previewController == null) {
          return;
        }
        final value = _previewController!.value;
        if (!value.isInitialized) {
          return;
        }

        final positionMs = value.position.inMilliseconds;
        final isPlaying = value.isPlaying;
        final didAdvanceEnough =
            (positionMs - _lastPreviewPositionMs).abs() >= 120;
        final playbackStateChanged = isPlaying != _lastPreviewIsPlaying;

        if ((isPlaying && didAdvanceEnough) || playbackStateChanged) {
          _lastPreviewPositionMs = positionMs;
          _lastPreviewIsPlaying = isPlaying;
          setState(() {});
        }
      });

      setState(() {
        _timelineState = timelineState.copy();
        _thumbnails = thumbs;
        _thumbnailStepSeconds = thumbnailStepSeconds <= 0
            ? 1.0
            : thumbnailStepSeconds;
        _undoStack.clear();
        _leftTrimUndoIndex = null;
        _rightTrimUndoIndex = null;
        _error = null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _applyAndClose() async {
    final state = _timelineState;
    if (state == null || _isApplying) {
      return;
    }

    if (state.segments.isEmpty) {
      _showSnack('Add at least one segment.');
      return;
    }

    setState(() {
      _isApplying = true;
    });

    widget.controller.applyTimelineEdits(state: state, speed: _speed);

    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) {
      return;
    }

    Navigator.of(context).pop(true);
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

  void _togglePreviewPlayback() {
    final controller = _previewController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _lastPreviewIsPlaying = controller.value.isPlaying;
    });
  }

  void _seekPreview(double seconds) {
    final controller = _previewController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    final total = controller.value.duration.inMilliseconds / 1000.0;
    final safeSeconds = seconds.clamp(0.0, total);
    controller.seekTo(Duration(milliseconds: (safeSeconds * 1000).round()));
  }

  void _seekBy(double deltaSeconds) {
    _seekPreview(_currentPreviewSeconds + deltaSeconds);
  }

  void _setSpeed(double speed) {
    if ((_speed - speed).abs() < 0.001) {
      return;
    }

    _pushUndoState();
    setState(() {
      _speed = speed;
    });
  }

  void _selectSegment(int index) {
    final state = _timelineState;
    if (state == null || index < 0 || index >= state.segments.length) {
      return;
    }

    setState(() {
      _selectedSegmentIndex = index;
    });

    _seekPreview(state.segments[index].start);
  }

  void _deleteSelectedSegment() {
    final state = _timelineState;
    if (state == null || _selectedSegmentIndex < 0) {
      return;
    }

    if (_selectedSegmentIndex >= state.segments.length) {
      return;
    }

    _pushUndoState();
    setState(() {
      state.segments.removeAt(_selectedSegmentIndex);
      _selectedSegmentIndex = -1;
    });
  }

  void _trimLeft(int index, double deltaSeconds) {
    final state = _timelineState;
    if (state == null || index < 0 || index >= state.segments.length) {
      return;
    }

    final segment = state.segments[index];
    final previousEnd = index > 0 ? state.segments[index - 1].end : 0.0;
    final maxStart = segment.end - _minSegmentDuration;

    var newStart = segment.start + deltaSeconds;
    if (newStart < previousEnd) {
      newStart = previousEnd;
    }
    if (newStart > maxStart) {
      newStart = maxStart;
    }
    if (newStart < 0.0) {
      newStart = 0.0;
    }

    setState(() {
      segment.start = newStart;
    });
  }

  void _trimRight(int index, double deltaSeconds) {
    final state = _timelineState;
    if (state == null || index < 0 || index >= state.segments.length) {
      return;
    }

    final segment = state.segments[index];
    final nextStart = index < state.segments.length - 1
        ? state.segments[index + 1].start
        : state.duration;
    final minEnd = segment.start + _minSegmentDuration;

    var newEnd = segment.end + deltaSeconds;
    if (newEnd > nextStart) {
      newEnd = nextStart;
    }
    if (newEnd < minEnd) {
      newEnd = minEnd;
    }
    if (newEnd > state.duration) {
      newEnd = state.duration;
    }

    setState(() {
      segment.end = newEnd;
    });
  }

  void _addSegmentAt(double tapSeconds) {
    final state = _timelineState;
    if (state == null) {
      return;
    }

    var start = tapSeconds;
    var end = start + _defaultSegmentDuration;

    if (start < 0) {
      start = 0;
    }
    if (end > state.duration) {
      end = state.duration;
      start = end - _defaultSegmentDuration;
      if (start < 0) {
        start = 0;
      }
    }

    var insertionIndex = 0;
    while (insertionIndex < state.segments.length &&
        state.segments[insertionIndex].start < start) {
      insertionIndex++;
    }

    final previousEnd = insertionIndex > 0
        ? state.segments[insertionIndex - 1].end
        : 0.0;
    final nextStart = insertionIndex < state.segments.length
        ? state.segments[insertionIndex].start
        : state.duration;

    if (start < previousEnd) {
      start = previousEnd;
    }
    if (end > nextStart) {
      end = nextStart;
    }

    if (end - start < _minSegmentDuration) {
      _showSnack('No space to add a segment here.');
      return;
    }

    final segment = TimelineSegment(start: start, end: end, score: 0.5);

    _pushUndoState();
    setState(() {
      state.segments.insert(insertionIndex, segment);
      _selectedSegmentIndex = insertionIndex;
    });

    _seekPreview(start);
  }

  bool _tapHitsSegment(double tapSeconds) {
    final state = _timelineState;
    if (state == null) {
      return false;
    }

    for (var i = 0; i < state.segments.length; i++) {
      final segment = state.segments[i];
      if (tapSeconds >= segment.start && tapSeconds <= segment.end) {
        _selectSegment(i);
        return true;
      }
    }
    return false;
  }

  void _addAtPlayhead() {
    _addSegmentAt(_currentPreviewSeconds);
  }

  void _pushUndoState() {
    final state = _timelineState;
    if (state == null) {
      return;
    }

    _undoStack.add(
      _EditorUndoSnapshot(
        state: state.copy(),
        speed: _speed,
        selectedSegmentIndex: _selectedSegmentIndex,
      ),
    );

    if (_undoStack.length > 80) {
      _undoStack.removeAt(0);
    }
  }

  void _undoLastEdit() {
    if (_undoStack.isEmpty) {
      return;
    }

    final previous = _undoStack.removeLast();
    final restoredState = previous.state.copy();
    final maxIndex = restoredState.segments.length - 1;

    setState(() {
      _timelineState = restoredState;
      _speed = previous.speed;
      if (previous.selectedSegmentIndex < 0 ||
          previous.selectedSegmentIndex > maxIndex) {
        _selectedSegmentIndex = -1;
      } else {
        _selectedSegmentIndex = previous.selectedSegmentIndex;
      }
      _leftTrimUndoIndex = null;
      _rightTrimUndoIndex = null;
    });
  }

  void _onTrimDragStart({required int index, required bool isLeft}) {
    final activeIndex = isLeft ? _leftTrimUndoIndex : _rightTrimUndoIndex;
    if (activeIndex == index) {
      return;
    }

    _pushUndoState();
    if (isLeft) {
      _leftTrimUndoIndex = index;
      return;
    }
    _rightTrimUndoIndex = index;
  }

  void _onTrimDragEnd({required bool isLeft}) {
    if (isLeft) {
      _leftTrimUndoIndex = null;
      return;
    }
    _rightTrimUndoIndex = null;
  }

  String _formatClock(double seconds) {
    final safe = seconds < 0 ? 0.0 : seconds;
    final totalHundredth = (safe * 100).round();
    final wholeSeconds = totalHundredth ~/ 100;
    final hundredth = totalHundredth % 100;
    final minutes = (wholeSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (wholeSeconds % 60).toString().padLeft(2, '0');
    final part = hundredth.toString().padLeft(2, '0');
    return '$minutes:$secs.$part';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _backgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Timeline Editor',
          style: GoogleFonts.inter(
            color: _primaryTextColor,
            fontWeight: FontWeight.w800,
            fontSize: 20,
          ),
        ),
        iconTheme: IconThemeData(color: _primaryTextColor),
      ),
      body: _isLoading
          ? SafeArea(
              bottom: false,
              child: Center(
                child: CupertinoActivityIndicator(
                  color: _trackAccentColor,
                  radius: 14,
                ),
              ),
            )
          : _error != null
          ? SafeArea(
              bottom: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(color: _primaryTextColor),
                  ),
                ),
              ),
            )
          : SafeArea(bottom: false, child: _buildContent()),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: CupertinoButton(
          onPressed: _isApplying ? null : _applyAndClose,
          color: _buttonBackgroundColor,
          borderRadius: BorderRadius.circular(14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_isApplying) ...[
                CupertinoActivityIndicator(
                  color: _buttonForegroundColor,
                  radius: 8,
                ),
                const SizedBox(width: 10),
              ],
              Text(
                _isApplying ? 'Applying...' : 'Apply Edits',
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
    );
  }

  Widget _buildContent() {
    final state = _timelineState!;
    final previewController = _previewController;

    final previewDuration =
        previewController == null || !previewController.value.isInitialized
        ? state.duration
        : (previewController.value.duration.inMilliseconds / 1000.0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      children: [
        Container(
          decoration: BoxDecoration(
            color: _surfaceColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _surfaceOutlineColor),
          ),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio:
                      previewController == null ||
                          !previewController.value.isInitialized
                      ? 9 / 16
                      : (previewController.value.aspectRatio == 0
                            ? 9 / 16
                            : previewController.value.aspectRatio),
                  child:
                      previewController == null ||
                          !previewController.value.isInitialized
                      ? Container(color: _surfaceSoftColor)
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            VideoPlayer(previewController),
                            Positioned(
                              left: 8,
                              top: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${_formatClock(_currentPreviewSeconds)} / ${_formatClock(previewDuration)}',
                                  style: GoogleFonts.inter(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              right: 8,
                              bottom: 8,
                              child: CupertinoButton(
                                onPressed: _togglePreviewPlayback,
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
              const SizedBox(height: 10),
              Text(
                'Playback Speed',
                style: GoogleFonts.inter(
                  color: _primaryTextColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [1.0, 1.25, 1.5]
                    .map((value) {
                      final selected = (_speed - value).abs() < 0.001;
                      return ChoiceChip(
                        label: Text('${value}x'),
                        selected: selected,
                        selectedColor: _trackAccentColor.withValues(
                          alpha: 0.22,
                        ),
                        backgroundColor: _surfaceSoftColor,
                        labelStyle: GoogleFonts.inter(
                          color: selected
                              ? _primaryTextColor
                              : _secondaryTextColor,
                          fontWeight: FontWeight.w700,
                        ),
                        side: BorderSide(
                          color: selected
                              ? _trackAccentColor
                              : _surfaceOutlineColor,
                        ),
                        onSelected: (_) => _setSpeed(value),
                      );
                    })
                    .toList(growable: false),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: _surfaceColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _surfaceOutlineColor),
          ),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Timeline',
                    style: GoogleFonts.inter(
                      color: _primaryTextColor,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${state.segments.length} segments',
                    style: GoogleFonts.inter(
                      color: _secondaryTextColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _undoStack.isEmpty ? null : _undoLastEdit,
                  icon: const Icon(Icons.undo_rounded, size: 16),
                  label: Text(
                    'Undo',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _primaryTextColor,
                    side: BorderSide(color: _surfaceOutlineColor),
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Tap empty space to add. Drag edge handles to trim precisely.',
                style: GoogleFonts.inter(
                  color: _secondaryTextColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final safeDuration = state.duration <= 0
                      ? 1.0
                      : state.duration;
                  final desiredCellCount =
                      (safeDuration / _thumbnailStepSeconds).ceil();
                  final visualCellCount = desiredCellCount.clamp(24, 220);
                  final timelineWidth = (safeDuration * _pixelsPerSecond).clamp(
                    width,
                    12000.0,
                  );
                  final cellWidth = timelineWidth / visualCellCount;
                  final secondsPerPixel = safeDuration / timelineWidth;
                  final majorTickEvery = (visualCellCount / 8).ceil().clamp(
                    1,
                    12,
                  );
                  final playheadX =
                      (_currentPreviewSeconds / safeDuration * timelineWidth)
                          .clamp(0.0, timelineWidth - 1);

                  return SizedBox(
                    height: 176,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _isDark
                            ? const Color(0xFF080B11)
                            : const Color(0xFFF5F8FC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _surfaceOutlineColor),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: GestureDetector(
                          onTapDown: (details) {
                            final tapSeconds =
                                (details.localPosition.dx / timelineWidth) *
                                safeDuration;
                            if (!_tapHitsSegment(tapSeconds)) {
                              _addSegmentAt(tapSeconds);
                            }
                          },
                          child: SizedBox(
                            width: timelineWidth,
                            child: Stack(
                              children: [
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  height: 22,
                                  child: Row(
                                    children: List.generate(visualCellCount, (
                                      index,
                                    ) {
                                      final isMajor =
                                          index % majorTickEvery == 0;
                                      final secondMark =
                                          ((index / visualCellCount) *
                                                  safeDuration)
                                              .round();
                                      return SizedBox(
                                        width: cellWidth,
                                        child: Stack(
                                          children: [
                                            Align(
                                              alignment: Alignment.topLeft,
                                              child: Container(
                                                width: 1,
                                                height: isMajor ? 13 : 7,
                                                color: _isDark
                                                    ? Colors.white.withValues(
                                                        alpha: 0.24,
                                                      )
                                                    : Colors.black.withValues(
                                                        alpha: 0.18,
                                                      ),
                                              ),
                                            ),
                                            if (isMajor)
                                              Positioned(
                                                top: 10,
                                                left: 4,
                                                child: Text(
                                                  '${secondMark}s',
                                                  style: GoogleFonts.inter(
                                                    color: _secondaryTextColor,
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    }),
                                  ),
                                ),
                                Positioned(
                                  top: 28,
                                  left: 0,
                                  right: 0,
                                  height: 52,
                                  child: Row(
                                    children: List.generate(visualCellCount, (
                                      index,
                                    ) {
                                      final hasThumbs = _thumbnails.isNotEmpty;
                                      final thumbIndex = hasThumbs
                                          ? (((index + 0.5) / visualCellCount) *
                                                    _thumbnails.length)
                                                .floor()
                                                .clamp(
                                                  0,
                                                  _thumbnails.length - 1,
                                                )
                                          : -1;
                                      final thumbPath = hasThumbs
                                          ? _thumbnails[thumbIndex]
                                          : null;
                                      return SizedBox(
                                        width: cellWidth,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 0.6,
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                            child: thumbPath != null
                                                ? Image.file(
                                                    File(thumbPath),
                                                    fit: BoxFit.cover,
                                                    errorBuilder:
                                                        (
                                                          _,
                                                          __,
                                                          ___,
                                                        ) => Container(
                                                          color:
                                                              _surfaceSoftColor,
                                                        ),
                                                  )
                                                : Container(
                                                    color: _surfaceSoftColor,
                                                  ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ),
                                ),
                                Positioned(
                                  top: 88,
                                  left: 0,
                                  right: 0,
                                  height: 70,
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _isDark
                                          ? Colors.white.withValues(alpha: 0.03)
                                          : Colors.black.withValues(
                                              alpha: 0.03,
                                            ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                                ...List.generate(state.segments.length, (
                                  index,
                                ) {
                                  final segment = state.segments[index];
                                  final isSelected =
                                      index == _selectedSegmentIndex;
                                  final safeStart = segment.start.clamp(
                                    0.0,
                                    safeDuration,
                                  );
                                  final safeEnd = segment.end.clamp(
                                    safeStart,
                                    safeDuration,
                                  );
                                  final safeDurationSeconds =
                                      safeEnd - safeStart;
                                  final left =
                                      (safeStart / safeDuration) *
                                      timelineWidth;
                                  var segmentWidth =
                                      ((safeDurationSeconds / safeDuration) *
                                              timelineWidth)
                                          .clamp(44.0, timelineWidth)
                                          .toDouble();
                                  if (left + segmentWidth > timelineWidth) {
                                    segmentWidth = (timelineWidth - left)
                                        .clamp(24.0, timelineWidth)
                                        .toDouble();
                                  }
                                  final canShowLabel = segmentWidth >= 96;
                                  final canShowDelete =
                                      isSelected && segmentWidth >= 138;

                                  return Positioned(
                                    top: 95,
                                    left: left,
                                    width: segmentWidth,
                                    height: 56,
                                    child: GestureDetector(
                                      onTap: () => _selectSegment(index),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: isSelected
                                                ? [
                                                    _trackAccentColor
                                                        .withValues(
                                                          alpha: 0.80,
                                                        ),
                                                    _trackAccentColor
                                                        .withValues(
                                                          alpha: 0.55,
                                                        ),
                                                  ]
                                                : [
                                                    _trackAccentColor
                                                        .withValues(
                                                          alpha: 0.62,
                                                        ),
                                                    _trackAccentColor
                                                        .withValues(
                                                          alpha: 0.38,
                                                        ),
                                                  ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: isSelected
                                                ? _trackAccentColor
                                                : _trackAccentColor.withValues(
                                                    alpha: 0.52,
                                                  ),
                                            width: isSelected ? 1.5 : 1,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onHorizontalDragStart: (_) {
                                                _onTrimDragStart(
                                                  index: index,
                                                  isLeft: true,
                                                );
                                              },
                                              onHorizontalDragUpdate:
                                                  (details) {
                                                    _trimLeft(
                                                      index,
                                                      details.delta.dx *
                                                          secondsPerPixel,
                                                    );
                                                  },
                                              onHorizontalDragEnd: (_) {
                                                _onTrimDragEnd(isLeft: true);
                                              },
                                              onHorizontalDragCancel: () {
                                                _onTrimDragEnd(isLeft: true);
                                              },
                                              child: Container(
                                                width: 14,
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.22),
                                                  borderRadius:
                                                      const BorderRadius.horizontal(
                                                        left: Radius.circular(
                                                          10,
                                                        ),
                                                      ),
                                                ),
                                                child: const Icon(
                                                  Icons.drag_handle_rounded,
                                                  size: 12,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                    ),
                                                child: canShowLabel
                                                    ? Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .center,
                                                        children: [
                                                          Text(
                                                            '${safeStart.toStringAsFixed(1)} - ${safeEnd.toStringAsFixed(1)}s',
                                                            style:
                                                                GoogleFonts.inter(
                                                                  color: Colors
                                                                      .white,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  fontSize: 10,
                                                                ),
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                          if (canShowDelete)
                                                            GestureDetector(
                                                              onTap:
                                                                  _deleteSelectedSegment,
                                                              child: Padding(
                                                                padding:
                                                                    const EdgeInsets.only(
                                                                      top: 2,
                                                                    ),
                                                                child: const Icon(
                                                                  Icons
                                                                      .delete_rounded,
                                                                  color: Colors
                                                                      .white,
                                                                  size: 15,
                                                                ),
                                                              ),
                                                            ),
                                                        ],
                                                      )
                                                    : Center(
                                                        child: Container(
                                                          width: 6,
                                                          height: 6,
                                                          decoration:
                                                              const BoxDecoration(
                                                                color: Colors
                                                                    .white,
                                                                shape: BoxShape
                                                                    .circle,
                                                              ),
                                                        ),
                                                      ),
                                              ),
                                            ),
                                            GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onHorizontalDragStart: (_) {
                                                _onTrimDragStart(
                                                  index: index,
                                                  isLeft: false,
                                                );
                                              },
                                              onHorizontalDragUpdate:
                                                  (details) {
                                                    _trimRight(
                                                      index,
                                                      details.delta.dx *
                                                          secondsPerPixel,
                                                    );
                                                  },
                                              onHorizontalDragEnd: (_) {
                                                _onTrimDragEnd(isLeft: false);
                                              },
                                              onHorizontalDragCancel: () {
                                                _onTrimDragEnd(isLeft: false);
                                              },
                                              child: Container(
                                                width: 14,
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.22),
                                                  borderRadius:
                                                      const BorderRadius.horizontal(
                                                        right: Radius.circular(
                                                          10,
                                                        ),
                                                      ),
                                                ),
                                                child: const Icon(
                                                  Icons.drag_handle_rounded,
                                                  size: 12,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                                Positioned(
                                  left: playheadX - 0.75,
                                  top: 0,
                                  bottom: 0,
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 1.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.92,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: playheadX - 6,
                                  top: 0,
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 12,
                                      height: 12,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _addAtPlayhead,
                      icon: const Icon(
                        Icons.add_circle_outline_rounded,
                        size: 17,
                      ),
                      label: Text(
                        'Add At Playhead',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _primaryTextColor,
                        side: BorderSide(color: _surfaceOutlineColor),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _selectedSegmentIndex >= 0
                          ? _deleteSelectedSegment
                          : null,
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: Text(
                        'Delete Selected',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _primaryTextColor,
                        side: BorderSide(color: _surfaceOutlineColor),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _seekBy(-2.0),
                      icon: const Icon(Icons.fast_rewind_rounded, size: 17),
                      label: Text(
                        'Back 2s',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _primaryTextColor,
                        side: BorderSide(color: _surfaceOutlineColor),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _seekBy(2.0),
                      icon: const Icon(Icons.fast_forward_rounded, size: 17),
                      label: Text(
                        'Forward 2s',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _primaryTextColor,
                        side: BorderSide(color: _surfaceOutlineColor),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EditorUndoSnapshot {
  const _EditorUndoSnapshot({
    required this.state,
    required this.speed,
    required this.selectedSegmentIndex,
  });

  final TimelineState state;
  final double speed;
  final int selectedSegmentIndex;
}
