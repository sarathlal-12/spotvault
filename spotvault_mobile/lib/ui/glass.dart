import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../app_state.dart';

// ---------------------------------------------------------------------------
// The Glass look (3.0): see-through panels over a soft glow taken from the
// cover of the song that is playing.
// ---------------------------------------------------------------------------

/// Where the glow comes from: the playing song's cover, else the last played one.
String? glowSource() {
  final t = playerService.current;
  if (t != null) {
    final f = store.artFor(t);
    if (f != null) return f.path;
    final web = playerService.onlineArt[t.id];
    if (web != null) return web;
  }
  for (final r in store.recentTracks) {
    final f = store.artFor(r);
    if (f != null) return f.path;
  }
  return null;
}

final Map<String, Future<ui.Image?>> _glows = {};

/// A small, very soft copy of a cover, made once per song. Its brightness is
/// adjusted so text stays readable on every cover, white ones included.
Future<ui.Image?> coverGlow(String source, {required bool dark}) {
  final key = '$dark|$source';
  final hit = _glows.remove(key);
  if (_glows.length > 8) _glows.remove(_glows.keys.first);
  return _glows[key] = hit ?? _makeGlow(source, dark);
}

double _linear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
double _luminance(num r, num g, num b) => 0.2126 * _linear(r / 255) + 0.7152 * _linear(g / 255) + 0.0722 * _linear(b / 255);

/// Tones a cover's pixels (RGBA) in place: dark enough for white text, or
/// light enough for dark text. The colours themselves stay.
void toneGlow(Uint8List px, {required bool dark}) {
  final lums = <double>[];
  for (var i = 0; i < px.length; i += 4) {
    // A little more colour, like light through glass.
    final grey = 0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];
    for (var c = 0; c < 3; c++) {
      px[i + c] = (grey + (px[i + c] - grey) * 1.2).round().clamp(0, 255);
    }
    px[i + 3] = 255;
    lums.add(_luminance(px[i], px[i + 1], px[i + 2]));
  }
  lums.sort();
  if (dark) {
    final bright = lums[(lums.length * 0.92).floor().clamp(0, lums.length - 1)];
    final k = bright <= 0.075 ? 1.0 : math.pow(0.075 / bright, 1 / 2.2).toDouble();
    for (var i = 0; i < px.length; i += 4) {
      px[i] = (px[i] * k + 4).round().clamp(0, 255);
      px[i + 1] = (px[i + 1] * k + 3).round().clamp(0, 255);
      px[i + 2] = (px[i + 2] * k + 7).round().clamp(0, 255);
    }
  } else {
    final dim = lums[(lums.length * 0.08).floor()];
    // Mix with near-white until the darkest parts are bright enough.
    final from = math.pow(dim, 1 / 2.2), want = math.pow(0.5, 1 / 2.2);
    final mix = from >= want ? 0.5 : ((want - from) / (0.97 - from)).clamp(0.5, 0.9);
    for (var i = 0; i < px.length; i += 4) {
      for (var c = 0; c < 3; c++) {
        px[i + c] = (px[i + c] + ((c == 1 ? 248 : 251) - px[i + c]) * mix).round().clamp(0, 255);
      }
    }
  }
}

Future<ui.Image?> _makeGlow(String source, bool dark) async {
  try {
    final Uint8List bytes;
    if (source.startsWith('http')) {
      final res = await http.get(Uri.parse(source)).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      bytes = res.bodyBytes;
    } else {
      bytes = await File(source).readAsBytes();
    }
    const n = 24;
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: n, targetHeight: n);
    final small = (await codec.getNextFrame()).image;
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    final px = Uint8List.fromList(data!.buffer.asUint8List());
    toneGlow(px, dark: dark);
    final buffer = await ui.ImmutableBuffer.fromUint8List(px);
    final toned = (await (await ui.ImageDescriptor.raw(buffer, width: n, height: n, pixelFormat: ui.PixelFormat.rgba8888).instantiateCodec()).getNextFrame()).image;
    const size = 128.0;
    final rec = ui.PictureRecorder();
    Canvas(rec)
      ..clipRect(const Rect.fromLTWH(0, 0, size, size))
      ..drawImageRect(
          toned,
          const Rect.fromLTWH(0, 0, 24, 24),
          const Rect.fromLTWH(-12, -12, size + 24, size + 24),
          Paint()
            ..filterQuality = FilterQuality.medium
            ..imageFilter = ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9, tileMode: TileMode.clamp));
    return await rec.endRecording().toImage(size.toInt(), size.toInt());
  } catch (e) {
    debugPrint('cover glow failed: $e');
    return null;
  }
}

/// The glow itself, filling its parent. [source] null follows the playing song.
class CoverGlow extends StatefulWidget {
  final String? source;
  final bool? dark;
  const CoverGlow({super.key, this.source, this.dark});

  @override
  State<CoverGlow> createState() => _CoverGlowState();
}

class _CoverGlowState extends State<CoverGlow> {
  final Listenable _changes = Listenable.merge([playerService, store]);
  String? _wanted;
  ui.Image? _image;
  bool _dark = true;

  @override
  void initState() {
    super.initState();
    if (widget.source == null) _changes.addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(CoverGlow old) {
    super.didUpdateWidget(old);
    _check();
  }

  @override
  void dispose() {
    _changes.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted) return;
    final dark = widget.dark ?? pal.dark;
    final source = widget.source ?? glowSource();
    final key = '$dark|$source';
    if (key == _wanted) return;
    _wanted = key;
    if (source == null) {
      _show(null, dark);
      return;
    }
    coverGlow(source, dark: dark).then((img) {
      if (mounted && _wanted == key) _show(img, dark);
    });
  }

  void _show(ui.Image? img, bool dark) {
    void set() {
      _image = img;
      _dark = dark;
    }

    // The first check runs while the widget is being built.
    if (!_built) {
      set();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(set);
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  bool _built = false;

  @override
  Widget build(BuildContext context) {
    _built = true;
    _check(); // light/dark switched
    final dark = widget.dark ?? pal.dark;
    final img = _dark == dark ? _image : null;
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        // Until a cover is there: the look's own violet glow.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xFF252A66), Color(0xFF50307A), Color(0xFF572542)]
                  : const [Color(0xFFD5D8FB), Color(0xFFE4D3F3), Color(0xFFF7DCE8)],
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 900),
          layoutBuilder: (cur, old) => Stack(fit: StackFit.expand, children: [...old, if (cur != null) cur]),
          child: img == null
              ? const SizedBox.expand()
              : SizedBox.expand(key: ObjectKey(img), child: RawImage(image: img, fit: BoxFit.cover, filterQuality: FilterQuality.medium)),
        ),
        if (dark)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x330C0912), Color(0x000C0912), Color(0x000C0912), Color(0x590C0912)],
                stops: [0, 0.25, 0.55, 1],
              ),
            ),
          ),
      ]),
    );
  }
}

/// Puts the glow behind a page in the Glass look; other looks are untouched.
class GlassPage extends StatelessWidget {
  final Widget child;
  const GlassPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        // Always two layers, so switching looks keeps the page's state.
        isGlass ? ColoredBox(color: pal.bg, child: const CoverGlow()) : const SizedBox.shrink(),
        child,
      ]);
}

/// Gives every page that slides in its own glow, then moves it like the
/// platform does. Without it the page below would show through the glass.
class GlassTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const GlassTransitions(this.inner);

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      inner.buildTransitions(route, context, animation, secondaryAnimation, GlassPage(child: child));
}

/// A frosted panel for bars that float over scrolling content.
class FrostedBar extends StatelessWidget {
  final Widget child;
  final double radius;
  const FrostedBar({super.key, required this.child, this.radius = 24});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            position: DecorationPosition.background,
            decoration: BoxDecoration(
              color: pal.dark ? const Color(0x8C1C1526) : const Color(0xB3FFFFFF),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: pal.line),
            ),
            child: child,
          ),
        ),
      );
}
