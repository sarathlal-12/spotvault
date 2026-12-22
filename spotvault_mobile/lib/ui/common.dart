import 'dart:io';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'wave_shape.dart';
import '../library_store.dart';
import 'aurora.dart';
import 'glass.dart';
import 'menus.dart';
import 'now_playing_screen.dart';
import 'wave_progress.dart';

/// Square artwork with a music-note fallback.
class ArtImage extends StatelessWidget {
  final File? file;
  final double size;
  final double radius;
  final IconData fallback;

  const ArtImage({super.key, required this.file, required this.size, this.radius = 6, this.fallback = Icons.music_note});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          // Minimal look: calm greys; Crimson: the brand gradient.
          colors: isMinimal
              ? (pal.dark ? const [Color(0xFF2A2A2D), Color(0xFF55524E)] : const [Color(0xFFB9B5AE), Color(0xFF8E8B86)])
              : [const Color(0xFFA31C1B).withValues(alpha: 0.75), kForest.withValues(alpha: 0.85)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(fallback, color: Colors.white.withValues(alpha: 0.9), size: size * 0.42),
    );
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final Widget img = file == null
          ? placeholder
          : Image.file(
              file!,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * dpr).round(),
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => placeholder,
            );
    // Cloud look: big covers get the wavy shape, small ones are round.
    if (isCloud) {
      return size >= 72 ? ClipPath(clipper: const WaveClipper(), child: img) : ClipOval(child: img);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: img);
  }
}

class TrackArt extends StatelessWidget {
  final Track track;
  final double size;
  final double radius;
  const TrackArt(this.track, {super.key, this.size = 48, this.radius = 10});

  @override
  Widget build(BuildContext context) {
    final web = store.artFor(track) == null ? playerService.onlineArt[track.id] : null;
    if (web == null) return ArtImage(file: store.artFor(track), size: size, radius: radius);
    // An online song (Trending queue): its cover from the web.
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.network(web, width: size, height: size, fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => ArtImage(file: null, size: size, radius: radius)),
    );
  }
}

/// One row in a song list. Tapping plays [list] starting at this song.
class TrackTile extends StatelessWidget {
  final Track track;
  final List<Track> list;
  final int index;
  final bool showArt;

  /// The playlist this list shows, if any (song menu can remove from it).
  final PlaylistInfo? playlist;

  const TrackTile({super.key, required this.track, required this.list, required this.index, this.showArt = true, this.playlist});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([playerService, store]),
      builder: (context, _) {
        final isCurrent = playerService.current?.id == track.id;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: showArt ? TrackArt(track) : null,
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: isCurrent ? kAccent : kText, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            track.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: kMuted, fontSize: 13),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isCurrent)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: EqBars(color: kAccent, height: 14, bars: 3, playing: playerService.player.playing),
                ),
              if (store.isLiked(track.id))
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Icon(Icons.favorite, color: kPink, size: 16),
                ),
              if (store.momentsOf(track.id).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Icon(Icons.push_pin_rounded, color: kPink.withValues(alpha: 0.8), size: 15),
                ),
              IconButton(
                tooltip: 'More',
                icon: Icon(Icons.more_vert, color: kMuted),
                onPressed: () => showTrackMenu(context, track, playlist: playlist),
              ),
            ],
          ),
          onTap: () => playerService.playTracks(list, start: index),
          onLongPress: () => showTrackMenu(context, track, playlist: playlist),
        );
      },
    );
  }
}

void showTrackMenu(BuildContext context, Track t, {PlaylistInfo? playlist}) => showSongMenu(context, t, playlist: playlist);

/// Glass dock above the bottom navigation showing the current song.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([playerService, store]),
      builder: (context, _) {
        final t = playerService.current;
        if (t == null) return const SizedBox.shrink();
        final p = playerService.player;
        final online = playerService.currentOnlineSong;
        return MiniPlayerBar(
          track: t,
          playing: p.playing,
          liked: store.isLiked(t.id),
          // Trending queue: save the song instead of liking it, and an arrow to open the player.
          onSave: online == null || playerService.onlineSave == null ? null : () => playerService.onlineSave!(context, online),
          progress: p.positionStream.map((pos) {
            final total = p.duration?.inMilliseconds ?? 0;
            return total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
          }),
          onOpen: () => openNowPlaying(context),
          onSeek: playerService.seekToFraction,
          onNext: playerService.next,
          onPrevious: playerService.previous,
          onLike: () => store.toggleLike(t.id),
          onPlayPause: playerService.togglePlay,
        );
      },
    );
  }
}

/// The mini player's look. Always its natural height, wherever it is placed
/// (a screen's bottom bar may offer it the whole screen height).
class MiniPlayerBar extends StatelessWidget {
  final Track track;
  final bool playing;
  final bool liked;
  final Stream<double> progress;
  final VoidCallback onOpen, onNext, onPrevious, onLike, onPlayPause;
  final VoidCallback? onSave;

  /// Drag along the progress line to jump in the song (0..1). Null: not draggable.
  final void Function(double)? onSeek;
  const MiniPlayerBar({
    this.onSave,
    this.onSeek,
    super.key,
    required this.track,
    required this.playing,
    required this.liked,
    required this.progress,
    required this.onOpen,
    required this.onNext,
    required this.onPrevious,
    required this.onLike,
    required this.onPlayPause,
  });

  @override
  Widget build(BuildContext context) {
    final t = track;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onOpen,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) onOpen();
          },
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v < -300) onNext();
            if (v > 300) onPrevious();
          },
          child: _miniPanel(
            decoration: BoxDecoration(
              color: pal.dark ? const Color(0xF2171717) : const Color(0xF5FFFFFF),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: kLine),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: pal.dark ? 0.35 : 0.10), blurRadius: 30, offset: const Offset(0, 12)),
              ],
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
                  child: Row(
                    children: [
                      Hero(tag: 'art', child: TrackArt(t, size: 44, radius: 12)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: kText)),
                            Text(t.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 12)),
                          ],
                        ),
                      ),
                      if (playing) Padding(padding: const EdgeInsets.only(right: 4), child: EqBars(color: kAccent, height: 14, bars: 3)),
                      if (onSave != null) ...[
                        IconButton(tooltip: 'Save to playlists', icon: Icon(Icons.download_rounded, color: kText), onPressed: onSave),
                        IconButton(tooltip: 'Open the player', icon: Icon(Icons.keyboard_arrow_up_rounded, color: kText), onPressed: onOpen),
                      ] else
                        IconButton(
                          tooltip: liked ? 'Remove from Liked Songs' : 'Add to Liked Songs',
                          icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? kPink : kMuted),
                          onPressed: onLike,
                        ),
                      Pressable(
                        onTap: onPlayPause,
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(color: kText, shape: BoxShape.circle),
                          child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: kBg, size: 26, semanticLabel: playing ? 'Pause' : 'Play'),
                        ),
                      ),
                    ],
                  ),
                ),
                // Progress line with the moving wave above the played part.
                // Drag along it to seek (2.5.0); the rest of the bar still swipes songs.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 18,
                  child: WaveTint(
                    track: t,
                    builder: (context, color) => StreamBuilder<double>(
                      stream: progress,
                      builder: (context, snap) => _SeekLine(
                        value: snap.data ?? 0,
                        onSeek: onSeek,
                        builder: (v) => WaveProgress(value: v, playing: playing, color: color, waveHeight: 16),
                        knobColor: color,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The mini player's progress line: shows [value]; while dragged it follows the
/// finger, shows a dot, and seeks when let go.
class _SeekLine extends StatefulWidget {
  final double value;
  final void Function(double)? onSeek;
  final Widget Function(double value) builder;
  final Color knobColor;
  const _SeekLine({required this.value, required this.onSeek, required this.builder, required this.knobColor});

  @override
  State<_SeekLine> createState() => _SeekLineState();
}

class _SeekLineState extends State<_SeekLine> {
  double? drag;

  void _at(Offset local, double width) => setState(() => drag = (local.dx / width).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final v = drag ?? widget.value;
    if (widget.onSeek == null) return widget.builder(v);
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      void done() {
        final d = drag;
        if (d != null) widget.onSeek!(d);
        setState(() => drag = null);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => _at(d.localPosition, w),
        onHorizontalDragUpdate: (d) => _at(d.localPosition, w),
        onHorizontalDragEnd: (_) => done(),
        onHorizontalDragCancel: () => setState(() => drag = null),
        onTapUp: (d) {
          _at(d.localPosition, w);
          done();
        },
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: widget.builder(v)),
          if (drag != null)
            Positioned(
              left: (v * w - 7).clamp(0.0, w - 14),
              bottom: 2,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: widget.knobColor, shape: BoxShape.circle, boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black38)]),
              ),
            ),
        ]),
      );
    });
  }
}

void openNowPlaying(BuildContext context) {
  Navigator.of(context).push(PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 480),
    reverseTransitionDuration: const Duration(milliseconds: 360),
    pageBuilder: (_, __, ___) => const GlassPage(child: NowPlayingScreen()),
    transitionsBuilder: (_, anim, __, child) {
      final c = CurvedAnimation(parent: anim, curve: const Cubic(0.2, 0.8, 0.2, 1), reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: c,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(c),
          child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(c), child: child),
        ),
      );
    },
  ));
}

/// The mini player's body: frosted in the Glass look, solid otherwise.
Widget _miniPanel({required BoxDecoration decoration, required Widget child}) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: isGlass ? FrostedBar(child: child) : Container(decoration: decoration, clipBehavior: Clip.antiAlias, child: child),
    );

/// Playlist grid columns: 2 on a phone held upright, more when it is turned
/// sideways or on a bigger screen (2.5.0).
int gridColumns(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w < 500 ? 2 : (w / 200).floor().clamp(3, 6);
}
