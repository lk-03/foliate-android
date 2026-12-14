import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../models/reader_settings.dart';

/// Wraps the current and adjacent page widgets in [RepaintBoundary] snapshots
/// and drives a 3D page-curl transition via GPU [ui.FragmentProgram] (with a
/// `Canvas` strip-mesh fallback when shaders are unavailable).
class RepaintPageCurlHost extends StatefulWidget {
  final Widget currentPage;
  final Widget? nextPage;
  final Widget? prevPage;
  final int pageKey;
  final PageAnimationMode animationMode;
  final bool reduceAnimation;
  final Color pageBackgroundColor;
  final VoidCallback onNextPage;
  final VoidCallback onPrevPage;
  final VoidCallback onToggleControls;

  const RepaintPageCurlHost({
    super.key,
    required this.currentPage,
    this.nextPage,
    this.prevPage,
    required this.pageKey,
    required this.animationMode,
    required this.reduceAnimation,
    required this.pageBackgroundColor,
    required this.onNextPage,
    required this.onPrevPage,
    required this.onToggleControls,
  });

  @override
  State<RepaintPageCurlHost> createState() => _RepaintPageCurlHostState();
}

class _RepaintPageCurlHostState extends State<RepaintPageCurlHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _currentBoundaryKey = GlobalKey();
  final GlobalKey _nextBoundaryKey = GlobalKey();
  final GlobalKey _prevBoundaryKey = GlobalKey();

  late final AnimationController _animController;
  ui.FragmentProgram? _curlProgram;

  ui.Image? _frontSnapshot;
  ui.Image? _targetSnapshot;
  bool _isDragging = false;
  bool _isAnimatingTurn = false;
  double _dragProgress = 0.0; // 0.0..1.0
  int _turnDirection = 1; // 1 = next, -1 = prev
  bool _pendingCommit = false;
  Offset _touchNorm = const Offset(0.88, 0.72);

  bool get _curlEnabled =>
      !widget.reduceAnimation &&
      (widget.animationMode == PageAnimationMode.curl ||
          widget.animationMode == PageAnimationMode.curlShader);

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..addListener(() {
        if (mounted) {
          setState(() => _dragProgress = _animController.value);
        }
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          final committed = _pendingCommit && status == AnimationStatus.completed;
          final dir = _turnDirection;
          _clearSnapshots();
          setState(() {
            _isAnimatingTurn = false;
            _isDragging = false;
            _dragProgress = 0.0;
            _pendingCommit = false;
          });
          if (committed) {
            if (dir > 0) {
              widget.onNextPage();
            } else {
              widget.onPrevPage();
            }
          }
        }
      });
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/page_curl.frag');
      if (mounted) {
        setState(() => _curlProgram = program);
      }
    } catch (_) {
      // Software renderers or widget tests without shader asset use Canvas strip fallback.
    }
  }

  @override
  void didUpdateWidget(covariant RepaintPageCurlHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageKey != widget.pageKey && !_isAnimatingTurn) {
      _clearSnapshots();
    }
  }

  void _clearSnapshots() {
    _frontSnapshot?.dispose();
    _frontSnapshot = null;
    _targetSnapshot?.dispose();
    _targetSnapshot = null;
  }

  @override
  void dispose() {
    _clearSnapshots();
    _animController.dispose();
    super.dispose();
  }

  Future<ui.Image?> _captureBoundary(GlobalKey key) async {
    try {
      final ctx = key.currentContext;
      if (ctx == null) return null;
      final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) return null;
      final dpr = MediaQuery.of(context).devicePixelRatio.clamp(1.0, 2.0);
      return await boundary.toImage(pixelRatio: dpr);
    } catch (_) {
      return null;
    }
  }

  Future<void> _triggerAnimatedTurn(int direction) async {
    if (_isAnimatingTurn || _isDragging) return;
    if (direction > 0 && widget.nextPage == null) return;
    if (direction < 0 && widget.prevPage == null) return;

    if (!_curlEnabled) {
      if (direction > 0) {
        widget.onNextPage();
      } else {
        widget.onPrevPage();
      }
      return;
    }

    final front = await _captureBoundary(_currentBoundaryKey);
    final target = await _captureBoundary(
      direction > 0 ? _nextBoundaryKey : _prevBoundaryKey,
    );
    if (!mounted) {
      front?.dispose();
      target?.dispose();
      return;
    }

    if (front == null || target == null) {
      front?.dispose();
      target?.dispose();
      if (direction > 0) {
        widget.onNextPage();
      } else {
        widget.onPrevPage();
      }
      return;
    }

    _clearSnapshots();
    _frontSnapshot = front;
    _targetSnapshot = target;
    setState(() {
      _turnDirection = direction;
      _isAnimatingTurn = true;
      _pendingCommit = true;
      _dragProgress = 0.0;
    });
    _animController.forward(from: 0.0);
  }

  Future<void> _onHorizontalDragStart(DragStartDetails details) async {
    if (!_curlEnabled || _isAnimatingTurn) return;
    final width = context.size?.width ?? 360.0;
    final direction = details.localPosition.dx >= width * 0.45 ? 1 : -1;
    if (direction > 0 && widget.nextPage == null) return;
    if (direction < 0 && widget.prevPage == null) return;

    final front = await _captureBoundary(_currentBoundaryKey);
    final target = await _captureBoundary(
      direction > 0 ? _nextBoundaryKey : _prevBoundaryKey,
    );
    if (!mounted || front == null || target == null) {
      front?.dispose();
      target?.dispose();
      return;
    }

    _clearSnapshots();
    _frontSnapshot = front;
    _targetSnapshot = target;
    final size = context.size;
    final normTouch = (size != null && size.width > 0 && size.height > 0)
        ? Offset(
            (details.localPosition.dx / size.width).clamp(0.05, 0.95),
            (details.localPosition.dy / size.height).clamp(0.05, 0.95),
          )
        : const Offset(0.88, 0.72);
    setState(() {
      _isDragging = true;
      _turnDirection = direction;
      _dragProgress = 0.02;
      _touchNorm = normTouch;
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_isDragging || _frontSnapshot == null) return;
    final size = context.size;
    final width = (size?.width ?? 360.0).clamp(120.0, 2000.0);
    final height = (size?.height ?? 640.0).clamp(120.0, 3000.0);
    final delta = -details.delta.dx * _turnDirection / width;
    setState(() {
      _dragProgress = (_dragProgress + delta).clamp(0.0, 1.0);
      _touchNorm = Offset(
        (details.localPosition.dx / width).clamp(0.05, 0.95),
        (details.localPosition.dy / height).clamp(0.05, 0.95),
      );
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    final velocity = details.primaryVelocity ?? 0.0;
    final velocityCommit = (_turnDirection > 0 && velocity < -300) ||
        (_turnDirection < 0 && velocity > 300);
    final shouldCommit = velocityCommit || _dragProgress > 0.35;

    setState(() {
      _isDragging = false;
      _isAnimatingTurn = true;
      _pendingCommit = shouldCommit;
    });

    if (shouldCommit) {
      _animController.forward(from: _dragProgress);
    } else {
      _animController.reverse(from: _dragProgress);
    }
  }

  void _handleTapUp(TapUpDetails details) {
    if (_isDragging || _isAnimatingTurn) return;
    final width = context.size?.width ?? 360.0;
    final ratio = details.localPosition.dx / width;
    if (ratio <= 0.25) {
      _triggerAnimatedTurn(-1);
    } else if (ratio >= 0.75) {
      _triggerAnimatedTurn(1);
    } else {
      widget.onToggleControls();
    }
  }

  @override
  Widget build(BuildContext context) {
    final showCurlOverlay = (_isDragging || _isAnimatingTurn) &&
        _frontSnapshot != null &&
        _targetSnapshot != null;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapUp: _handleTapUp,
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Off-screen pre-rendered adjacent pages for instant RepaintBoundary.toImage() capture
          if (_curlEnabled && widget.nextPage != null)
            IgnorePointer(
              child: Opacity(
                opacity: 0.001,
                child: RepaintBoundary(
                  key: _nextBoundaryKey,
                  child: widget.nextPage!,
                ),
              ),
            ),
          if (_curlEnabled && widget.prevPage != null)
            IgnorePointer(
              child: Opacity(
                opacity: 0.001,
                child: RepaintBoundary(
                  key: _prevBoundaryKey,
                  child: widget.prevPage!,
                ),
              ),
            ),

          // Live active page
          RepaintBoundary(
            key: _currentBoundaryKey,
            child: widget.currentPage,
          ),

          // GPU shader / Canvas strip-mesh 3D curl transition overlay
          if (showCurlOverlay)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _PageCurlPainter(
                    program: _curlProgram,
                    frontImage: _frontSnapshot!,
                    targetImage: _targetSnapshot!,
                    progress: _dragProgress,
                    direction: _turnDirection,
                    touchNorm: _touchNorm,
                    paperColor: widget.pageBackgroundColor,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PageCurlPainter extends CustomPainter {
  final ui.FragmentProgram? program;
  final ui.Image frontImage;
  final ui.Image targetImage;
  final double progress;
  final int direction;
  final Offset touchNorm;
  final Color paperColor;

  const _PageCurlPainter({
    required this.program,
    required this.frontImage,
    required this.targetImage,
    required this.progress,
    required this.direction,
    required this.touchNorm,
    required this.paperColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    if (program != null &&
        (frontImage.width > 0 && targetImage.width > 0)) {
      try {
        final shader = program!.fragmentShader();
        shader.setFloat(0, size.width);
        shader.setFloat(1, size.height);
        shader.setFloat(2, progress);
        shader.setFloat(3, direction.toDouble());
        shader.setFloat(4, touchNorm.dx);
        shader.setFloat(5, touchNorm.dy);
        // Tuned conical defaults: radius=0.085, coneTilt=0.38, apexY=-0.25, shadow=0.34
        shader.setFloat(6, 0.085);
        shader.setFloat(7, 0.38);
        shader.setFloat(8, -0.25);
        shader.setFloat(9, 0.34);
        shader.setFloat(10, paperColor.r);
        shader.setFloat(11, paperColor.g);
        shader.setFloat(12, paperColor.b);
        shader.setImageSampler(0, frontImage);
        shader.setImageSampler(1, targetImage);
        canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
        return;
      } catch (_) {
        // Fall through to Canvas strip-mesh curl fallback
      }
    }

    _paintCanvasStripFallback(canvas, size);
  }

  void _paintCanvasStripFallback(Canvas canvas, Size size) {
    final dstRect = Offset.zero & size;
    final targetSrc = Rect.fromLTWH(
      0,
      0,
      targetImage.width.toDouble(),
      targetImage.height.toDouble(),
    );
    canvas.drawImageRect(targetImage, targetSrc, dstRect, Paint());

    final foldX = direction > 0
        ? size.width * (1.0 - progress)
        : size.width * progress;

    // Draw flat region of front page up to the fold line
    canvas.save();
    if (direction > 0) {
      canvas.clipRect(Rect.fromLTWH(0, 0, foldX, size.height));
    } else {
      canvas.clipRect(Rect.fromLTWH(foldX, 0, size.width - foldX, size.height));
    }
    final frontSrc = Rect.fromLTWH(
      0,
      0,
      frontImage.width.toDouble(),
      frontImage.height.toDouble(),
    );
    canvas.drawImageRect(frontImage, frontSrc, dstRect, Paint());
    canvas.restore();

    // Draw curled back-sheet spine strip + soft fold shadow
    final curlWidth = (size.width * 0.14 * math.sin(progress * math.pi))
        .clamp(6.0, 64.0);
    final shadowRect = direction > 0
        ? Rect.fromLTWH(foldX, 0, curlWidth, size.height)
        : Rect.fromLTWH(foldX - curlWidth, 0, curlWidth, size.height);

    final gradient = LinearGradient(
      begin: direction > 0 ? Alignment.centerLeft : Alignment.centerRight,
      end: direction > 0 ? Alignment.centerRight : Alignment.centerLeft,
      colors: [
        Colors.black.withValues(alpha: 0.28),
        paperColor.withValues(alpha: 0.92),
        Colors.black.withValues(alpha: 0.12),
        Colors.transparent,
      ],
    );
    canvas.drawRect(
      shadowRect,
      Paint()..shader = gradient.createShader(shadowRect),
    );
  }

  @override
  bool shouldRepaint(covariant _PageCurlPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.direction != direction ||
      oldDelegate.touchNorm != touchNorm ||
      oldDelegate.paperColor != paperColor ||
      oldDelegate.frontImage != frontImage ||
      oldDelegate.targetImage != targetImage ||
      oldDelegate.program != program;
}
