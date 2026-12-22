import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show FileSaveLocation, XTypeGroup, getSaveLocation;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../library_store.dart';
import '../listening.dart';
import 'aurora.dart';
import 'common.dart';
import 'glass.dart';
import 'welcome_screen.dart' show SpotVaultMark;

/// The song in the library, to play it or show its cover (null when deleted).
Track? _trackOf(HeardSong? s) => s == null ? null : store.tracks[s.id];

Widget _art(HeardSong? s, double size, double radius, {IconData icon = Icons.music_note_rounded}) {
  final t = _trackOf(s);
  final file = t == null ? null : store.artFor(t);
  return ExcludeSemantics(child: ArtImage(file: file, size: size, radius: radius, fallback: icon));
}

/// Home card: this week's listening. Opens the summary.
class ListeningCard extends StatelessWidget {
  final VoidCallback onTap;
  const ListeningCard({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([listenHistory, store]),
        builder: (context, _) {
          final p = pal;
          final s = listenHistory.summary(ListenRange.week);
          final top = s.artists.isEmpty ? null : s.artists.first.$1;
          final most = s.bars.fold<int>(1, (m, b) => math.max(m, b.ms));
          return Semantics(
            button: true,
            child: GlassCard(
              radius: 24,
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
              onTap: onTap,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Your listening · last 7 days', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(listenTime(s.totalMs), style: TextStyle(fontSize: 34, height: 1.1, fontWeight: FontWeight.w500, letterSpacing: -1.2, color: p.text)),
                    ),
                    const SizedBox(height: 4),
                    Text(top == null ? 'Play something to start' : 'Most played: $top',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: p.muted)),
                  ]),
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.chevron_right_rounded, size: 20, color: p.text),
                  const SizedBox(height: 8),
                  ExcludeSemantics(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                      for (final b in s.bars)
                        Container(
                          width: 7,
                          height: 5 + 41 * b.ms / most,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(color: b.ms == most ? p.text : p.text.withValues(alpha: 0.32), borderRadius: BorderRadius.circular(4)),
                        ),
                    ]),
                  ),
                ]),
              ]),
            ),
          );
        },
      );
}

void openListening(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ListeningScreen()));

/// "Your listening": time, songs and artists for a range you pick.
/// [wide] is the Windows page: no back button, cards side by side.
class ListeningScreen extends StatefulWidget {
  final bool wide;
  const ListeningScreen({super.key, this.wide = false});

  @override
  State<ListeningScreen> createState() => _ListeningScreenState();
}

class _ListeningScreenState extends State<ListeningScreen> {
  ListenRange range = ListenRange.week;

  void _pick(ListenRange r) => setState(() => range = r);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([listenHistory, store]),
        builder: (context, _) {
          final s = listenHistory.summary(range);
          return widget.wide ? _wide(context, s) : _phone(context, s);
        },
      );

  Widget _phone(BuildContext context, ListenSummary s) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(padding: EdgeInsets.fromLTRB(16, 10, 16, 28 + MediaQuery.paddingOf(context).bottom), children: [
                Row(children: [
                  GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => Navigator.maybePop(context)),
                  Expanded(child: Text('Your listening', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kText))),
                  const SizedBox(width: 44),
                ]),
                const SizedBox(height: 14),
                _Ranges(range: range, onPick: _pick),
                const SizedBox(height: 14),
                _TimeCard(s),
                const SizedBox(height: 14),
                _SongsCard(s),
                const SizedBox(height: 14),
                _ArtistsCard(s),
                const SizedBox(height: 14),
                _shareButton(context, s),
              ]),
            ),
          ),
        ),
      );

  Widget _wide(BuildContext context, ListenSummary s) => LayoutBuilder(builder: (context, c) {
        Widget pair(Widget a, Widget b) => c.maxWidth < 700
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 14), b])
            : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: a), const SizedBox(width: 14), Expanded(child: b)]));
        return ListView(padding: const EdgeInsets.fromLTRB(30, 28, 30, 30), children: [
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Your listening', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -0.6, color: kText)),
            Wrap(spacing: 12, runSpacing: 12, children: [
              SizedBox(width: math.min(400, c.maxWidth - 60), child: _Ranges(range: range, onPick: _pick)),
              _shareButton(context, s),
            ]),
          ]),
          const SizedBox(height: 18),
          pair(_TimeCard(s), _ArtistsCard(s, big: true)),
          const SizedBox(height: 14),
          _SongsCard(s),
        ]);
      });

  Widget _shareButton(BuildContext context, ListenSummary s) => FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: isMinimal ? kText : kViolet,
          foregroundColor: isMinimal ? kBg : Colors.white,
          minimumSize: const Size(0, 52),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        onPressed: s.isEmpty ? null : () => showListeningShare(context, s),
        icon: const Icon(Icons.ios_share_rounded, size: 19),
        label: const Text('Share as image'),
      );
}

class _Ranges extends StatelessWidget {
  final ListenRange range;
  final ValueChanged<ListenRange> onPick;
  const _Ranges({required this.range, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final p = pal;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: p.dark ? p.glass : p.surface, borderRadius: BorderRadius.circular(99), border: Border.all(color: p.line)),
      child: Row(children: [
        for (final r in ListenRange.values)
          Expanded(
            // "All time" is longer than "Year".
            flex: r.label.length > 6 ? 12 : 10,
            child: Semantics(
              button: true,
              selected: r == range,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(r),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: r == range ? p.text : p.text.withValues(alpha: 0), borderRadius: BorderRadius.circular(99)),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(r.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: r == range ? p.bg : p.text)),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _TimeCard extends StatelessWidget {
  final ListenSummary s;
  const _TimeCard(this.s);

  @override
  Widget build(BuildContext context) {
    final p = pal;
    final (big, unit) = listenTimeParts(s.totalMs);
    final tallest = s.bars.fold<int>(1, (m, b) => math.max(m, b.ms));
    final most = s.bars.where((b) => !b.total).fold<int>(1, (m, b) => math.max(m, b.ms));
    return GlassCard(
      radius: 30,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Time listened', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: big, style: TextStyle(fontSize: 56, height: 1.15, fontWeight: FontWeight.w400, letterSpacing: -2, color: p.text)),
            if (unit.isNotEmpty) TextSpan(text: ' $unit', style: TextStyle(fontSize: 22, color: p.muted)),
          ])),
        ),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final b in s.bars)
            Expanded(
              child: Tooltip(
                message: '${b.label}: ${listenTime(b.ms)}',
                triggerMode: TooltipTriggerMode.tap,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    height: 4 + 88 * b.ms / tallest,
                    constraints: const BoxConstraints(maxWidth: 34),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      // All time: an outline, so it doesn't read as one more month.
                      color: b.total ? p.text.withValues(alpha: 0.1) : b.ms == most ? p.text : p.text.withValues(alpha: 0.38),
                      border: b.total ? Border.all(color: p.text.withValues(alpha: 0.6), width: 1.5) : null,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  const SizedBox(height: 7),
                  FittedBox(fit: BoxFit.scaleDown, child: Text(b.label, maxLines: 1, style: TextStyle(fontSize: 11, color: p.muted))),
                ]),
              ),
            ),
        ]),
        if (s.songsSince != null) ...[
          const SizedBox(height: 12),
          Text('Songs and artists are counted since ${s.songsSince!.day} ${_months[s.songsSince!.month - 1]}.', style: TextStyle(fontSize: 12, color: p.muted)),
        ],
      ]),
    );
  }
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

TextStyle get _head => TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kText);

String _songCount(int n) => '$n song${n == 1 ? '' : 's'}';

/// The top five; "See all" opens the rest.
class _SongsCard extends StatelessWidget {
  final ListenSummary s;
  const _SongsCard(this.s);

  @override
  Widget build(BuildContext context) {
    final p = pal;
    return GlassCard(
      radius: 30,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Top songs', style: _head)),
          if (s.songs.isNotEmpty) Text(_songCount(s.songs.length), style: TextStyle(fontSize: 13, color: p.muted)),
        ]),
        const SizedBox(height: 6),
        if (s.songs.isEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 10, top: 4), child: Text('A song counts after 20 seconds of listening.', style: TextStyle(fontSize: 13, color: p.muted))),
        for (var i = 0; i < math.min(5, s.songs.length); i++) _SongRow(s, i),
        if (s.songs.length > 5)
          SizedBox(
            width: double.infinity,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: p.text, minimumSize: const Size(0, 48)),
              onPressed: () => _showAllSongs(context, s.range),
              child: Text('See all ${_songCount(s.songs.length)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ),
          ),
      ]),
    );
  }
}

/// Song number [i] of the summary. A tap plays the list from there.
class _SongRow extends StatelessWidget {
  final ListenSummary s;
  final int i;
  const _SongRow(this.s, this.i);

  void _play() {
    final list = [for (final r in s.songs) if (_trackOf(r.song) != null) _trackOf(r.song)!];
    playerService.playTracks(list, start: list.indexOf(_trackOf(s.songs[i].song)!), shuffle: false);
  }

  @override
  Widget build(BuildContext context) {
    final p = pal, r = s.songs[i];
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _trackOf(r.song) == null ? null : _play,
      child: SizedBox(
        height: 58,
        child: Row(children: [
          SizedBox(
            width: 26,
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('${i + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.muted))),
          ),
          _art(r.song, 42, 13),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text)),
              Text(r.song.artist.isEmpty ? 'Unknown artist' : r.song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
            ]),
          ),
          const SizedBox(width: 10),
          Text('${r.plays} play${r.plays == 1 ? '' : 's'}', style: TextStyle(fontSize: 13, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

/// Every song of a range: a page on phones, a window on Windows.
void _showAllSongs(BuildContext context, ListenRange range) {
  if (Platform.isWindows) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(clipBehavior: Clip.antiAlias, child: SizedBox(width: 560, height: 680, child: ListeningSongs(range: range))),
    );
  } else {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: SafeArea(bottom: false, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: ListeningSongs(range: range)))),
      ),
    ));
  }
}

class ListeningSongs extends StatelessWidget {
  final ListenRange range;
  const ListeningSongs({super.key, required this.range});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([listenHistory, store]),
        builder: (context, _) {
          final s = listenHistory.summary(range);
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(children: [
                GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => Navigator.maybePop(context)),
                Expanded(
                  child: Column(children: [
                    Text('Top songs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kText)),
                    Text('${range.label} · ${_songCount(s.songs.length)}', style: TextStyle(fontSize: 13, color: kMuted)),
                  ]),
                ),
                const SizedBox(width: 44),
              ]),
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(18, 4, 18, 24 + MediaQuery.paddingOf(context).bottom),
                itemCount: s.songs.length,
                itemExtent: 58,
                itemBuilder: (_, i) => Material(type: MaterialType.transparency, child: _SongRow(s, i)),
              ),
            ),
          ]);
        },
      );
}

class _ArtistsCard extends StatelessWidget {
  final ListenSummary s;
  final bool big;
  const _ArtistsCard(this.s, {this.big = false});

  @override
  Widget build(BuildContext context) {
    final p = pal;
    final top = s.artists.take(3).toList();
    final size = big ? 104.0 : 76.0;
    return GlassCard(
      radius: 30,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Top artists', style: _head),
        const SizedBox(height: 14),
        if (top.isEmpty)
          Text('Your most played artists show up here.', style: TextStyle(fontSize: 13, color: p.muted))
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: i >= top.length
                    ? const SizedBox()
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(children: [
                          ClipOval(child: _art(top[i].$3, size, size / 2, icon: Icons.person_rounded)),
                          const SizedBox(height: 7),
                          Text(top[i].$1,
                              maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.text)),
                          Text(listenTime(top[i].$2), style: TextStyle(fontSize: 12, color: p.muted)),
                        ]),
                      ),
              ),
          ]),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// The shareable image
// ---------------------------------------------------------------------------
const _shareSize = Size(405, 720);

/// The picture itself: always the dark Glass look, glowing like the top song's cover.
class ListeningShareCard extends StatelessWidget {
  final ListenSummary summary;
  const ListeningShareCard(this.summary, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    const text = Colors.white, muted = Color(0xD6FFFFFF);
    final name = store.userName.trim();
    final phrase = s.range.phrase;
    final t = s.songs.isEmpty ? null : _trackOf(s.songs.first.song);
    final cover = t == null ? null : store.artFor(t)?.path;
    BoxDecoration glass(double r) =>
        BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: BorderRadius.circular(r), border: Border.all(color: const Color(0x33FFFFFF)));
    Widget fact(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
            decoration: glass(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 12, color: muted)),
              const SizedBox(height: 3),
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return SizedBox.fromSize(
      size: _shareSize,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: text, decoration: TextDecoration.none),
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Color(0xFF17131C)),
          CoverGlow(source: cover, dark: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 34, 26, 28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const Row(children: [
                SpotVaultMark(size: 36, light: true),
                SizedBox(width: 11),
                Text('SpotVault', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ]),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name.isEmpty ? '${phrase[0].toUpperCase()}${phrase.substring(1)}' : '$name · $phrase',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: muted)),
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(listenTime(s.totalMs), style: const TextStyle(fontSize: 64, height: 1.15, fontWeight: FontWeight.w400, letterSpacing: -2.5))),
                const Text('of music', style: TextStyle(fontSize: 17, color: muted)),
              ]),
              if (s.songs.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: glass(30),
                  child: Column(children: [
                    for (final (i, r) in s.songs.take(3).indexed) ...[
                      if (i > 0) const SizedBox(height: 14),
                      Row(children: [
                        _art(r.song, 44, 13),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(r.song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                            Text(r.song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: muted)),
                          ]),
                        ),
                        const SizedBox(width: 10),
                        Text('${i + 1}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: muted)),
                      ]),
                    ],
                  ]),
                ),
              Row(children: [
                if (s.artists.isNotEmpty) fact('Top artist', s.artists.first.$1),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Turns the card behind [key] into a 1080 x 1920 PNG.
Future<List<int>> listeningPng(GlobalKey key) async {
  final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await box.toImage(pixelRatio: 1080 / _shareSize.width);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Shows the picture, with a button that shares it (phones) or saves it (Windows).
Future<void> showListeningShare(BuildContext context, ListenSummary summary) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ShareSheet(summary),
    );

class _ShareSheet extends StatefulWidget {
  final ListenSummary summary;
  const _ShareSheet(this.summary);

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  final _key = GlobalKey();
  bool _busy = false;
  String _message = '';

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _message = '';
    });
    // iPad shows the share menu next to the button.
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset(0, box.size.height - 80)) & Size(box.size.width, 60);
    try {
      final png = await listeningPng(_key);
      const file = 'SpotVault listening.png';
      if (Platform.isWindows) {
        final FileSaveLocation? to = await getSaveLocation(suggestedName: file, acceptedTypeGroups: const [XTypeGroup(label: 'Picture', extensions: ['png'])]);
        if (to != null) {
          final path = to.path.toLowerCase().endsWith('.png') ? to.path : '${to.path}.png';
          await File(path).writeAsBytes(png);
          _message = 'Saved.';
        }
      } else {
        final f = File('${(await getTemporaryDirectory()).path}/$file');
        await f.writeAsBytes(png, flush: true);
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'image/png')], sharePositionOrigin: origin));
      }
    } catch (e) {
      debugPrint('share image failed: $e');
      _message = Platform.isWindows ? "Couldn't save the image. Try another folder." : "Couldn't share the image. Try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.66),
                child: AspectRatio(
                  aspectRatio: _shareSize.aspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: FittedBox(child: RepaintBoundary(key: _key, child: ListeningShareCard(widget.summary))),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_message.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_message, style: TextStyle(color: kMuted, fontSize: 13))),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: isMinimal ? kText : kViolet,
                foregroundColor: isMinimal ? kBg : Colors.white,
                minimumSize: Size(Platform.isWindows ? 220 : double.infinity, 52),
                shape: const StadiumBorder(),
              ),
              onPressed: _busy ? null : _share,
              icon: Icon(Platform.isWindows ? Icons.save_alt_rounded : Icons.ios_share_rounded, size: 19),
              label: Text(Platform.isWindows ? 'Save image' : 'Share', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      );
}
