import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'results_screen.dart';

/// Aspect ratio for visiting/business card (e.g. ~85.6 x 53.98 mm).
const double _cardAspectRatio = 1.58;
const double _frameMargin = 24.0;

/// Returns the frame rect (RRect) for the given layout size.
RRect computeFrameRect(Size size) {
  double frameWidth = size.width - 2 * _frameMargin;
  double frameHeight = frameWidth / _cardAspectRatio;
  if (frameHeight > size.height - 2 * _frameMargin) {
    frameHeight = size.height - 2 * _frameMargin;
    frameWidth = frameHeight * _cardAspectRatio;
  }
  final left = (size.width - frameWidth) / 2;
  final top = (size.height - frameHeight) / 2;
  return RRect.fromRectAndRadius(
    Rect.fromLTWH(left, top, frameWidth, frameHeight),
    const Radius.circular(12),
  );
}

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  bool _isInitialized = false;
  bool _isCapturing = false;
  String? _error;

  /// Updated in layout so we can crop the captured image to the frame.
  Size _layoutSize = Size.zero;
  RRect? _frameRect;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() => _error = 'No camera found');
        return;
      }
      _controller = CameraController(
        _cameras.first,
        ResolutionPreset.high,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await _controller!.initialize();
      if (!mounted) return;
      setState(() => _isInitialized = true);
    } catch (e) {
      setState(() => _error = 'Camera error: $e');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<String?> _cropImageToFrame(String fullImagePath) async {
    if (_layoutSize.width <= 0 || _layoutSize.height <= 0 || _frameRect == null) {
      return null;
    }
    final bytes = await File(fullImagePath).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;

    final iw = decoded.width;
    final ih = decoded.height;
    final lw = _layoutSize.width;
    final lh = _layoutSize.height;
    final r = _frameRect!;

    final x = (r.left / lw * iw).round().clamp(0, iw);
    final y = (r.top / lh * ih).round().clamp(0, ih);
    final w = (r.width / lw * iw).round().clamp(1, iw - x);
    final h = (r.height / lh * ih).round().clamp(1, ih - y);

    final cropped = img.copyCrop(decoded, x: x, y: y, width: w, height: h);

    final dir = await getTemporaryDirectory();
    final outPath = '${dir.path}/cropped_card_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final outFile = File(outPath);
    await outFile.writeAsBytes(img.encodeJpg(cropped, quality: 95));
    return outPath;
  }

  Future<void> _captureAndOpenResults() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    setState(() => _isCapturing = true);
    try {
      final XFile file = await _controller!.takePicture();
      if (!mounted) return;
      final croppedPath = await _cropImageToFrame(file.path);
      if (!mounted) return;
      setState(() => _isCapturing = false);
      final pathToUse = croppedPath ?? file.path;
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => ResultsScreen(imagePath: pathToUse),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCapturing = false;
        _error = 'Capture failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ML Kit Scanner'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _buildCameraSection(),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isCapturing || !_isInitialized ? null : _captureAndOpenResults,
                  icon: _isCapturing
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.camera_alt, size: 28),
                  label: Text(_isCapturing ? 'Capturing...' : 'Capture Image'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraSection() {
    if (!_isInitialized || _controller == null) {
      return Center(
        child: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              )
            : const CircularProgressIndicator(),
      );
    }
    return Container(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: 1 / _controller!.value.aspectRatio,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final frameRect = computeFrameRect(size);

              SchedulerBinding.instance.addPostFrameCallback((_) {
                if (mounted && (_layoutSize != size || _frameRect != frameRect)) {
                  setState(() {
                    _layoutSize = size;
                    _frameRect = frameRect;
                  });
                }
              });

              return Stack(
                fit: StackFit.expand,
                children: [
                  ClipPath(
                    clipper: _FrameRectClipper(frameRect),
                    child: CameraPreview(_controller!),
                  ),
                  CustomPaint(
                    size: size,
                    painter: _FrameBorderPainter(frameRect: frameRect),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 12,
                    child: Center(
                      child: Text(
                        'Align visiting card within frame',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          shadows: const [
                            Shadow(color: Colors.black87, blurRadius: 4),
                            Shadow(color: Colors.black54, offset: Offset(1, 1)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FrameRectClipper extends CustomClipper<Path> {
  final RRect frameRect;

  _FrameRectClipper(this.frameRect);

  @override
  Path getClip(Size size) {
    return Path()..addRRect(frameRect);
  }

  @override
  bool shouldReclip(_FrameRectClipper oldClipper) =>
      oldClipper.frameRect != frameRect;
}

class _FrameBorderPainter extends CustomPainter {
  final RRect frameRect;

  _FrameBorderPainter({required this.frameRect});

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 3.0;
    const cornerLength = 28.0;
    final left = frameRect.left;
    final top = frameRect.top;
    final frameWidth = frameRect.width;
    final frameHeight = frameRect.height;

    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawRRect(frameRect, borderPaint);

    final cornerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 1.5
      ..strokeCap = StrokeCap.round;

    final c = cornerLength;
    canvas.drawLine(Offset(left, top + c), Offset(left, top), cornerPaint);
    canvas.drawLine(Offset(left, top), Offset(left + c, top), cornerPaint);
    canvas.drawLine(Offset(left + frameWidth - c, top), Offset(left + frameWidth, top), cornerPaint);
    canvas.drawLine(Offset(left + frameWidth, top), Offset(left + frameWidth, top + c), cornerPaint);
    canvas.drawLine(Offset(left + frameWidth, top + frameHeight - c), Offset(left + frameWidth, top + frameHeight), cornerPaint);
    canvas.drawLine(Offset(left + frameWidth, top + frameHeight), Offset(left + frameWidth - c, top + frameHeight), cornerPaint);
    canvas.drawLine(Offset(left + c, top + frameHeight), Offset(left, top + frameHeight), cornerPaint);
    canvas.drawLine(Offset(left, top + frameHeight), Offset(left, top + frameHeight - c), cornerPaint);
  }

  @override
  bool shouldRepaint(covariant _FrameBorderPainter oldDelegate) =>
      oldDelegate.frameRect != frameRect;
}
