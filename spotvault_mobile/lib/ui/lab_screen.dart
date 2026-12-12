import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_expiry.dart';
import '../app_state.dart';
import '../library_store.dart';
import '../song_list.dart';
import 'aurora.dart';
import 'car_mode.dart';
import 'common.dart';

/// Studio card: copy every playlist and song as text, to download them all
/// again on the Windows app or a new phone.
class SongListCard extends StatelessWidget {
  const SongListCard({super.key});

  Future<void> _copy(BuildContext context) async {
    final text = buildSongList(store);
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    final n = store.tracks.length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Copied $n song${n == 1 ? '' : 's'}. Paste it somewhere safe, like a note or a chat to yourself.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = pal;
    return GlassCard(
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Song list', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text('Every playlist and song as text. Paste it into the Windows app (Settings, Song list) to download them all.', style: TextStyle(color: p.muted, fontSize: 12)),
          ]),
        ),
        const SizedBox(width: 10),
        FilledButton.tonalIcon(onPressed: () => _copy(context), icon: const Icon(Icons.copy_rounded, size: 16), label: const Text('Copy')),
      ]),
    );
  }
}

/// iPhone only: how long until AltStore's 7-day signature runs out, with a
/// button that opens AltStore to refresh. Never shown on Android or Windows.
class AltStoreCard extends StatefulWidget {
  const AltStoreCard({super.key});

  @override
  State<AltStoreCard> createState() => _AltStoreCardState();
}

class _AltStoreCardState extends State<AltStoreCard> {
  @override
  void initState() {
    super.initState();
    appExpiry.refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: appExpiry,
        builder: (context, _) {
          final left = appExpiry.left;
          if (!AppExpiry.supported || left == null) return const SizedBox.shrink();
          final p = pal;
          final used = (1 - left.inMinutes / const Duration(days: 7).inMinutes).clamp(0.0, 1.0);
          final urgent = left < const Duration(days: 2);
          return Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.timer_outlined, color: urgent ? p.danger : p.text, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('AltStore refresh', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700))),
                  Text(left.isNegative ? 'Expired' : '${describeLeft(left)} left',
                      style: TextStyle(color: urgent ? p.danger : p.muted, fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(value: used, minHeight: 6, backgroundColor: p.track, color: urgent ? p.danger : kAccent),
                ),
                const SizedBox(height: 10),
                Text('Refresh SpotVault in AltStore before it runs out, or it stops opening. You get a reminder every 2 days. After a refresh this resets to 7 days by itself.',
                    style: TextStyle(color: p.muted, fontSize: 12)),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () async {
                    final ok = await launchUrl(Uri.parse('altstore://'), mode: LaunchMode.externalApplication).catchError((_) => false);
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't open AltStore. Open it from your home screen.")));
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Open AltStore'),
                ),
              ]),
            ),
          );
        },
      );
}

/// Studio (was Vault Lab): tools for how your music plays.
class LabScreen extends StatelessWidget {
  const LabScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 180),
          children: [
            FadeSlideIn(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tools for how your music plays', style: TextStyle(fontSize: 13, color: kMuted)),
                        const SizedBox(height: 2),
                        Text('Studio', style: displayStyle(28)),
                      ],
                    ),
                  ),
                  const ThemeToggle(),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // iPhone only (AltStore installs expire); hidden everywhere else.
            if (AppExpiry.supported) const AltStoreCard(),
            // Car mode is for phones; the Windows app doesn't show it.
            if (!Platform.isWindows) ...[
              const FadeSlideIn(delay: Duration(milliseconds: 30), child: CarModeCard()),
              const SizedBox(height: 14),
            ],
            const FadeSlideIn(delay: Duration(milliseconds: 45), child: LookCard()),
            const SizedBox(height: 14),
            if (!Platform.isWindows) ...[
              const FadeSlideIn(delay: Duration(milliseconds: 52), child: SongListCard()),
              const SizedBox(height: 14),
            ],
            const FadeSlideIn(delay: Duration(milliseconds: 60), child: _RewindCard()),
            const SizedBox(height: 14),
            const FadeSlideIn(delay: Duration(milliseconds: 120), child: _MomentsCard()),
            const SizedBox(height: 14),
            FadeSlideIn(
              delay: const Duration(milliseconds: 180),
              child: GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _FeatureRow(
                      glyph: Icons.bedtime_rounded,
                      tint: const Color(0xFFFACC15),
                      name: 'Smart Sleep',
                      desc: 'The sleep timer fades the music out slowly instead of stopping it suddenly.',
                      value: store.smartSleep,
                      onChanged: (v) {
                        store.smartSleep = v;
                        store.changed();
                      },
                    ),
                    _FeatureRow(
                      glyph: Icons.all_inclusive_rounded,
                      tint: const Color(0xFF34D399),
                      name: 'Keep playing',
                      desc: 'When a song or playlist ends, similar songs from your library keep the music going.',
                      value: store.autoplay,
                      onChanged: (v) {
                        store.autoplay = v;
                        store.changed();
                      },
                    ),
                    _FeatureRow(
                      glyph: Icons.blur_on_rounded,
                      tint: const Color(0xFF94A3B8),
                      name: 'Ghost Queue',
                      desc: 'Songs you save from Search play next as soon as they finish downloading.',
                      value: store.ghostQueue,
                      onChanged: (v) {
                        store.ghostQueue = v;
                        store.changed();
                      },
                      divider: true,
                    ),
                    const _FeatureRow(
                      glyph: Icons.all_inclusive_rounded,
                      tint: kCyan,
                      name: 'A–B Loop',
                      desc: 'On Now Playing, tap A–B at the start and again at the end of the part to repeat.',
                      divider: true,
                    ),
                    const _FeatureRow(
                      glyph: Icons.add_location_alt_rounded,
                      tint: kPink,
                      name: 'Moments',
                      desc: 'On Now Playing, tap Moment to pin your favourite part. Tap a pin to jump back.',
                      divider: true,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RewindCard extends StatelessWidget {
  const _RewindCard();

  static String _hm(int ms) {
    final m = ms ~/ 60000;
    if (m < 60) return '${m}m';
    return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final month = store.listeningSince(DateTime(now.year, now.month, 1));
    final week = store.listeningByDay(7);
    final top = store.topArtist;
    final maxDay = week.fold<int>(1, math.max);
    const labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return GlassCard(
      radius: 24,
      padding: const EdgeInsets.all(18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('REWIND', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: kAccent)),
                const SizedBox(height: 8),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: month.toDouble()),
                  duration: const Duration(milliseconds: 1200),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => Text(_hm(v.round()), style: displayStyle(32)),
                ),
                Text('this month, counted on this phone', style: TextStyle(fontSize: 12, color: kMuted)),
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: 'Top artist: ', style: TextStyle(color: kMuted)),
                    TextSpan(text: top ?? 'play something first', style: TextStyle(color: kText, fontWeight: FontWeight.w700)),
                  ]),
                  style: const TextStyle(fontSize: 13),
                  maxLines: 2,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            label: 'Listening time over the last 7 days',
            child: SizedBox(
              width: 132,
              height: 100,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2.5),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: 0.08 + 0.92 * week[i] / maxDay),
                              duration: Duration(milliseconds: 700 + 80 * i),
                              curve: Curves.easeOutBack,
                              builder: (_, f, __) => Container(
                                height: 78 * f.clamp(0.0, 1.1),
                                decoration: BoxDecoration(
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(6), bottom: Radius.circular(3)),
                                  gradient: i == 6
                                      ? LinearGradient(
                                          colors: [kEmber, kViolet], begin: Alignment.topCenter, end: Alignment.bottomCenter)
                                      : null,
                                  color: i == 6 ? null : kViolet.withValues(alpha: pal.dark ? 0.30 : 0.22),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(labels[now.subtract(Duration(days: 6 - i)).weekday - 1],
                                style: TextStyle(fontSize: 10, color: i == 6 ? kText : kMuted, fontWeight: FontWeight.w600)),
                          ],
                        ),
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
}

class _MomentsCard extends StatelessWidget {
  const _MomentsCard();

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (final e in store.moments.entries)
        if (store.tracks[e.key] != null && e.value.isNotEmpty) (store.tracks[e.key]!, e.value)
    ];
    return GlassCard(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('YOUR MOMENTS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: kPink)),
          const SizedBox(height: 6),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('No Moments yet. While a song plays, tap Moment on Now Playing to pin your favourite part.',
                  style: TextStyle(color: kMuted, fontSize: 13, height: 1.4)),
            )
          else
            for (final (t, ms) in entries.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    TrackArt(t, size: 42, radius: 12),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: kText)),
                          Text(t.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: kMuted)),
                        ],
                      ),
                    ),
                    for (final m in ms.take(3))
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Pressable(
                          onTap: () => _playFrom(t, m),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: kPink.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: kPink.withValues(alpha: 0.4)),
                            ),
                            child: Text(formatDuration(Duration(milliseconds: m)),
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kText)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Future<void> _playFrom(Track t, int ms) async {
    await playerService.playTracks([t]);
    await playerService.player.seek(Duration(milliseconds: ms));
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData glyph;
  final Color tint;
  final String name;
  final String desc;
  final bool? value;
  final ValueChanged<bool>? onChanged;
  final bool divider;
  const _FeatureRow({
    required this.glyph,
    required this.tint,
    required this.name,
    required this.desc,
    this.value,
    this.onChanged,
    this.divider = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(border: divider ? Border(top: BorderSide(color: kLine)) : null),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
            child: Icon(glyph, size: 20, color: pal.dark ? tint : Color.lerp(tint, Colors.black, 0.35)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kText)),
                const SizedBox(height: 2),
                Text(desc, style: TextStyle(fontSize: 12, color: kMuted, height: 1.35)),
              ],
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            Switch(value: value!, onChanged: onChanged),
          ],
        ],
      ),
    );
  }
}
