import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../app_state.dart';
import '../library_store.dart';
import '../pc_link.dart';
import 'aurora.dart';
import 'common.dart';
import 'other_version.dart';
import 'menus.dart';
import 'trending_view.dart' show PhoneTrendingBackend;
import '../recognize/recognize_sheet.dart';

enum _Mode { library, online }

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final ctrl = TextEditingController();
  _Mode mode = _Mode.library;

  // Online search state
  List<OnlineSong> results = [];
  bool searching = false;
  String? error;
  String lastQuery = '';
  int _searchId = 0;
  String? _previewLoading;

  // Live search: results follow the text box; suggestions appear while typing.
  Timer? _typingTimer;
  Timer? _suggestTimer;
  List<String> suggestions = [];
  int _suggestId = 0;

  @override
  void initState() {
    super.initState();
    searchTarget.addListener(_onTarget);
  }

  /// A playlist's "Add songs from the web" switches to Find new songs.
  void _onTarget() {
    if (searchTarget.value != null && mounted) setState(() => mode = _Mode.online);
  }

  @override
  void dispose() {
    searchTarget.removeListener(_onTarget);
    _typingTimer?.cancel();
    _suggestTimer?.cancel();
    ctrl.dispose();
    super.dispose();
  }

  /// Called on every keystroke in "Find new songs".
  void _typed() {
    _typingTimer?.cancel();
    _suggestTimer?.cancel();
    final q = ctrl.text.trim();
    if (q.isEmpty) {
      _searchId++;
      setState(() {
        suggestions = [];
        results = [];
        error = null;
        lastQuery = '';
        searching = false;
      });
      return;
    }
    _suggestTimer = Timer(const Duration(milliseconds: 200), () async {
      final id = ++_suggestId;
      final list = await pcLink.suggest(q);
      if (!mounted || id != _suggestId || ctrl.text.trim() != q) return;
      setState(() => suggestions = list.where((x) => x.toLowerCase() != q.toLowerCase()).take(5).toList());
    });
    if (q.length >= 2) {
      _typingTimer = Timer(const Duration(milliseconds: 500), () => _runOnline(typing: true));
    }
  }

  void _pickSuggestion(String text) {
    ctrl.text = text;
    ctrl.selection = TextSelection.collapsed(offset: text.length);
    setState(() => suggestions = []);
    _runOnline();
  }

  Future<void> _runOnline({bool typing = false}) async {
    _typingTimer?.cancel();
    final q = ctrl.text.trim();
    if (q.isEmpty) return;
    if (!typing) {
      FocusScope.of(context).unfocus();
      setState(() => suggestions = []);
    }
    if (q == lastQuery && results.isNotEmpty && !typing) return;
    final id = ++_searchId;
    setState(() {
      searching = true;
      error = null;
      lastQuery = q;
    });
    try {
      final r = await pcLink.search(q);
      if (!mounted || id != _searchId) return;
      setState(() => results = r);
    } catch (e) {
      if (!mounted || id != _searchId) return;
      setState(() {
        results = [];
        error = e is PcException
            ? e.message
            : pcLink.onPhone
                ? 'Search failed. Check your internet connection.'
                : 'Search failed. Check that SpotVault is open on your PC.';
      });
    } finally {
      if (mounted && id == _searchId) setState(() => searching = false);
    }
  }

  Future<void> _togglePreview(OnlineSong song) async {
    if (playerService.previewing && playerService.previewKey == song.url) {
      await playerService.stopPreview();
      return;
    }
    setState(() => _previewLoading = song.url);
    try {
      store.addRecentSearch(song.toJson());
      final uri = await pcLink.previewUri(song);
      await playerService.playPreview(uri, key: song.url, title: song.title, artist: song.artist, artUrl: song.thumb);
    } catch (e) {
      if (mounted) _snack(e is PcException ? e.message : "Couldn't play this song. Try another one.");
    } finally {
      if (mounted) setState(() => _previewLoading = null);
    }
  }

  Future<void> _download(OnlineSong song) async {
    if (store.playlists.isEmpty && !pcLink.onPhone) {
      _snack('No playlists yet. Sync your playlists from the PC first.');
      return;
    }
    final target = searchTarget.value == null ? null : store.playlistByFolder(searchTarget.value!);
    final pls = target != null
        ? [target]
        : await showModalBottomSheet<List<PlaylistInfo>>(
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
            builder: (ctx) => _PlaylistPicker(song: song),
          );
    if (pls == null || pls.isEmpty) return;
    store.addRecentSearch(song.toJson());
    final ghost = store.ghostQueue;
    _snack(ghost
        ? '"${song.title}" is in your Ghost Queue. It plays next once it reaches the phone.'
        : 'Saving "${song.title}" to ${_plNames(pls)}…');
    pcLink.download(song, pls.first, also: pls.skip(1).toList(), playWhenReady: ghost);
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final online = mode == _Mode.online;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(
              children: [
                Expanded(child: Text(online ? 'Find new songs' : 'Search', style: displayStyle(28))),
                const ThemeToggle(),
              ],
            ),
          ),
          ValueListenableBuilder<String?>(
            valueListenable: searchTarget,
            builder: (context, folder, _) {
              final pl = folder == null ? null : store.playlistByFolder(folder);
              if (pl == null) return const SizedBox();
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    Icon(Icons.playlist_add_rounded, color: kAccent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Text('Saving into ${pl.name}', style: TextStyle(color: kText, fontWeight: FontWeight.w600))),
                    IconButton(tooltip: 'Pick each time instead', onPressed: () => searchTarget.value = null, icon: const Icon(Icons.close_rounded, size: 18)),
                  ]),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _ModeSwitch(
              online: online,
              onChanged: (o) {
                setState(() => mode = o ? _Mode.online : _Mode.library);
                if (!o) playerService.stopPreview();
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: TextField(
              controller: ctrl,
              onChanged: (_) {
                if (online) {
                  _typed();
                } else {
                  setState(() {});
                }
              },
              onSubmitted: (_) => online ? _runOnline() : null,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: online ? 'Search any song or artist' : 'Songs, artists or albums',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: ctrl.text.isEmpty
                    ? IconButton(
                        tooltip: "What's this song?",
                        icon: Icon(Icons.graphic_eq_rounded, color: kAccent),
                        onPressed: () => showRecognizeSheet(context, _recognizer),
                      )
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          ctrl.clear();
                          online ? _typed() : setState(() {});
                        },
                      ),
                prefixIconColor: kAccent,
                suffixIconColor: kMuted,
              ),
            ),
          ),
          if (online)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 12, 2),
              child: ListenableBuilder(
                listenable: pcLink,
                builder: (context, _) => Row(
                  children: [
                    Container(width: 6, height: 6, decoration: const BoxDecoration(color: kCyan, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          pcLink.onPhone
                              ? 'Downloads on this phone · clean studio versions first'
                              : 'Downloads on your PC · clean studio versions first',
                          style: TextStyle(fontSize: 12, color: kMuted)),
                    ),
                    Text('Use my PC', style: TextStyle(fontSize: 12, color: kMuted)),
                    Transform.scale(
                      scale: 0.8,
                      child: Switch(
                        value: !pcLink.onPhone,
                        activeThumbColor: isInk ? kOnInk : Colors.white,
                        activeTrackColor: kAccent,
                        onChanged: (v) {
                          pcLink.setUseBridge(v);
                          setState(() {
                            results = [];
                            error = null;
                            lastQuery = '';
                          });
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (online && suggestions.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final sgt in suggestions)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: Icon(Icons.north_west_rounded, size: 14, color: kMuted),
                        label: Text(sgt),
                        onPressed: () => _pickSuggestion(sgt),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(child: online ? _onlineBody() : _libraryBody()),
        ],
      ),
    );
  }

  Widget _libraryBody() {
    final results = store.search(ctrl.text);
    if (ctrl.text.isEmpty) return RecognizeHero(backend: _recognizer);
    if (results.isEmpty) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Not on this phone yet', style: TextStyle(color: kMuted)),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnInk),
            onPressed: () {
              setState(() => mode = _Mode.online);
              _runOnline();
            },
            icon: const Icon(Icons.travel_explore),
            label: Text('Find "${ctrl.text.trim()}"'),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 180),
      itemCount: results.length,
      itemBuilder: (_, i) => TrackTile(track: results[i], list: results, index: i),
    );
  }

  Widget _onlineBody() {
    return ListenableBuilder(
      listenable: Listenable.merge([pcLink, playerService, store]),
      builder: (context, _) {
        final jobs = pcLink.jobs.reversed.toList();
        return CustomScrollView(
          slivers: [
            if (jobs.isNotEmpty) SliverToBoxAdapter(child: _JobsPanel(jobs: jobs)),
            // While typing, keep the last results on screen with a thin bar.
            if (searching && results.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: LinearProgressIndicator(minHeight: 2, color: kAccent, backgroundColor: Colors.transparent),
                ),
              ),
            if (searching && results.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator(color: kAccent)),
              )
            else if (error != null && results.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.wifi_off_rounded, color: kMuted, size: 42),
                      const SizedBox(height: 12),
                      Text(error!, textAlign: TextAlign.center, style: TextStyle(color: kMuted)),
                      const SizedBox(height: 16),
                      OutlinedButton(onPressed: _runOnline, child: const Text('Try again')),
                    ],
                  ),
                ),
              )
            else if (results.isEmpty && lastQuery.isEmpty && store.recentSearches.isEmpty)
              SliverFillRemaining(hasScrollBody: false, child: RecognizeHero(backend: _recognizer))
            else if (results.isEmpty && lastQuery.isEmpty && store.recentSearches.isNotEmpty) ...[
              SliverToBoxAdapter(child: SizedBox(height: 260, child: RecognizeHero(backend: _recognizer))),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 12, 4),
                  child: Row(children: [
                    Expanded(child: Text('Recent searches', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: kText))),
                    TextButton(onPressed: () => setState(store.clearRecentSearches), child: const Text('Clear')),
                  ]),
                ),
              ),
              SliverList.builder(
                itemCount: store.recentSearches.length,
                itemBuilder: (_, i) => _onlineTile(OnlineSong.fromJson(store.recentSearches[i])),
              ),
            ] else if (results.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _Hint(
                  icon: Icons.travel_explore,
                  text: lastQuery.isNotEmpty
                      ? 'No songs found for "$lastQuery".'
                      : pcLink.onPhone
                          ? 'Find any song, listen to it, then save it to a playlist.\nIt downloads straight to this phone. No PC needed.'
                          : 'Find any song, listen to it, then save it to one of your playlists.\nYour PC does the downloading, so keep SpotVault open on it.',
                ),
              )
            else
              SliverList.builder(
                itemCount: results.length,
                itemBuilder: (_, i) => _onlineTile(results[i]),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 180)),
          ],
        );
      },
    );
  }

  Widget _onlineTile(OnlineSong s) {
    final isPreview = playerService.previewing && playerService.previewKey == s.url;
    final loading = _previewLoading == s.url ||
        (isPreview &&
            (playerService.player.processingState == ProcessingState.loading ||
                playerService.player.processingState == ProcessingState.buffering));
    final job = pcLink.jobFor(s);
    final subtitle = [s.artist, s.duration].where((x) => x.isNotEmpty).join(' · ');

    Widget saveButton;
    if (job == null || job.state == DlState.failed) {
      saveButton = Pressable(
        onTap: () => _download(s),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(99), border: Border.all(color: kLine)),
          child: Text(job == null ? 'Save' : 'Retry', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kText)),
        ),
      );
    } else if (job.state == DlState.saved) {
      saveButton = Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(gradient: kBrandGradient, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_rounded, size: 16, color: kOnInk),
          const SizedBox(width: 4),
          Text('Saved', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kOnInk)),
        ]),
      );
    } else {
      saveButton = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: kAccent)),
      );
    }

    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isPreview ? kViolet.withValues(alpha: pal.dark ? 0.14 : 0.08) : Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isPreview ? kViolet.withValues(alpha: 0.35) : Colors.transparent),
      ),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: isPreview ? 'Stop preview of ${s.title}' : 'Preview ${s.title}',
            child: Pressable(
              onTap: () => _togglePreview(s),
              child: SizedBox(
                width: 54,
                height: 54,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    _NetArt(url: s.thumb, size: 54),
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.28), borderRadius: BorderRadius.circular(14)),
                    ),
                    if (isPreview && !loading) const _PreviewRing(),
                    loading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                        : Icon(isPreview ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 26),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: () => _togglePreview(s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: isPreview ? kAccent : kText, fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 12)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          saveButton,
        ],
      ),
    );
    // While a song is previewing, a slider under it moves through the song.
    if (!isPreview) return tile;
    return Column(mainAxisSize: MainAxisSize.min, children: [tile, const _PreviewSeek()]);
  }
}

/// Seek bar for the online song being previewed: drag to move through it.
class _PreviewSeek extends StatefulWidget {
  const _PreviewSeek();

  @override
  State<_PreviewSeek> createState() => _PreviewSeekState();
}

class _PreviewSeekState extends State<_PreviewSeek> {
  double? _drag; // seconds, while the thumb is held

  String _t(double secs) {
    final s = secs.round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final pl = playerService.player;
    return StreamBuilder<Duration>(
      stream: pl.positionStream,
      builder: (context, snap) {
        final total = (pl.duration ?? Duration.zero).inMilliseconds / 1000;
        final pos = _drag ?? ((snap.data ?? pl.position).inMilliseconds / 1000).clamp(0.0, total > 0 ? total : 0.0);
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Row(children: [
            SizedBox(width: 38, child: Text(_t(pos), style: TextStyle(color: kMuted, fontSize: 11))),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  activeTrackColor: kAccent,
                  thumbColor: kAccent,
                  inactiveTrackColor: kLine,
                ),
                child: Slider(
                  value: total > 0 ? pos : 0,
                  max: total > 0 ? total : 1,
                  onChanged: total > 0 ? (v) => setState(() => _drag = v) : null,
                  onChangeEnd: (v) async {
                    await pl.seek(Duration(milliseconds: (v * 1000).round()));
                    if (mounted) setState(() => _drag = null);
                  },
                ),
              ),
            ),
            SizedBox(width: 38, child: Text(total > 0 ? _t(total) : '--:--', textAlign: TextAlign.right, style: TextStyle(color: kMuted, fontSize: 11))),
          ]),
        );
      },
    );
  }
}

/// Library / Find new songs switch with a sliding highlight.
class _ModeSwitch extends StatelessWidget {
  final bool online;
  final ValueChanged<bool> onChanged;
  const _ModeSwitch({required this.online, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget option(String label, IconData icon, bool value) => Expanded(
          child: Semantics(
            button: true,
            selected: online == value,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(value),
              child: SizedBox(
                height: 44,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: online == value ? kOnInk : kMuted),
                    const SizedBox(width: 6),
                    Text(label,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: online == value ? kOnInk : kMuted)),
                  ],
                ),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: pal.dark ? pal.glass : pal.surface,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: kLine),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutBack,
            alignment: online ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  gradient: kBrandGradient,
                  borderRadius: BorderRadius.circular(99),
                  boxShadow: [BoxShadow(color: kViolet.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 6))],
                ),
              ),
            ),
          ),
          Row(children: [
            option('Your library', Icons.library_music_rounded, false),
            option('Find new songs', Icons.travel_explore_rounded, true),
          ]),
        ],
      ),
    );
  }
}

/// Expanding ring around the song being previewed.
class _PreviewRing extends StatefulWidget {
  const _PreviewRing();

  @override
  State<_PreviewRing> createState() => _PreviewRingState();
}

class _PreviewRingState extends State<_PreviewRing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Transform.scale(
        scale: 1 + 0.35 * _c.value,
        child: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kCyan.withValues(alpha: 0.9 * (1 - _c.value)), width: 2),
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Hint({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: kAccent.withValues(alpha: 0.8), size: 44),
              const SizedBox(height: 14),
              Text(text, textAlign: TextAlign.center, style: TextStyle(color: kMuted, height: 1.4)),
            ],
          ),
        ),
      );
}

/// Cover art from the internet, with the usual music-note fallback.
class _NetArt extends StatelessWidget {
  final String url;
  final double size;
  const _NetArt({required this.url, required this.size});

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      color: kCard,
      alignment: Alignment.center,
      child: Icon(Icons.music_note, color: kMuted, size: size * 0.45),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: url.isEmpty
          ? fallback
          : Image.network(url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
              loadingBuilder: (_, child, p) => p == null ? child : fallback),
    );
  }
}

/// Bottom sheet: which playlists should the song go into? Tick one or more;
/// the song is downloaded once and shows in each of them.
class _PlaylistPicker extends StatefulWidget {
  final OnlineSong song;
  const _PlaylistPicker({required this.song});

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  final ticked = <String>{};
  final extra = <PlaylistInfo>[]; // made here with "New playlist"

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final lists = [...extra, ...store.sortedPlaylists.where((p) => !extra.any((x) => x.folder == p.folder))];
    final chosen = [for (final p in lists) if (ticked.contains(p.folder)) p];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Row(
                children: [
                  _NetArt(url: song.thumb, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 2),
              child: Text('Save to playlists', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: kText)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text('Tick one or more. The song is saved once and shows in each.', style: TextStyle(color: kMuted, fontSize: 12)),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: lists.length + (pcLink.onPhone ? 1 : 0),
                itemBuilder: (_, i) {
                  if (pcLink.onPhone) {
                    if (i == lists.length) {
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                        leading: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                          child: Icon(Icons.add_rounded, color: kAccent),
                        ),
                        title: const Text('New playlist'),
                        subtitle: Text('Keep it on this phone', style: TextStyle(color: kMuted, fontSize: 12)),
                        onTap: () async {
                          final p = await createPlaylistFlow(context);
                          if (p != null && mounted) {
                            setState(() {
                              extra.add(p);
                              ticked.add(p.folder);
                            });
                          }
                        },
                      );
                    }
                  }
                  final p = lists[i];
                  final on = ticked.contains(p.folder);
                  return CheckboxListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    value: on,
                    onChanged: (v) => setState(() => v == true ? ticked.add(p.folder) : ticked.remove(p.folder)),
                    secondary: ArtImage(file: store.coverFor(p), size: 48, fallback: Icons.queue_music),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${p.trackIds.length} songs', style: TextStyle(color: kMuted, fontSize: 12)),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: chosen.isEmpty ? null : () => Navigator.pop(context, chosen),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(chosen.length > 1 ? 'Save to ${chosen.length} playlists' : 'Save'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _plNames(List<PlaylistInfo> l) => l.length == 1 ? l.first.name : '${l.length} playlists';

/// Save an online song into a playlist the user picks (used by Trending and
/// song recognition too).
Future<void> saveOnlineSongFlow(BuildContext context, OnlineSong song) async {
  if (store.playlists.isEmpty && !pcLink.onPhone) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No playlists yet. Sync your playlists from the PC first.')));
    return;
  }
  final pls = await showModalBottomSheet<List<PlaylistInfo>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _PlaylistPicker(song: song),
  );
  if (pls == null || pls.isEmpty || !context.mounted) return;
  final ghost = store.ghostQueue;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(ghost ? '"${song.title}" is in your Ghost Queue. It plays next once it reaches the phone.' : 'Saving "${song.title}" to ${_plNames(pls)}…')));
  pcLink.download(song, pls.first, also: pls.skip(1).toList(), playWhenReady: ghost);
}

/// Song recognition on the Search tab (results play and save like Trending).
final _recognizer = PhoneTrendingBackend();

/// Download progress for songs the user saved from search.
class _JobsPanel extends StatelessWidget {
  final List<DlJob> jobs;
  const _JobsPanel({required this.jobs});

  @override
  Widget build(BuildContext context) {
    final anyDone = jobs.any((j) => j.finished);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      decoration: BoxDecoration(
        color: pal.dark ? pal.glass : pal.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(jobs.any((j) => j.playWhenReady) ? 'Ghost Queue' : 'Downloads',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: kText)),
              ),
              if (anyDone) TextButton(onPressed: pcLink.clearFinished, child: const Text('Clear')),
            ],
          ),
          for (final j in jobs.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  _stateIcon(j.state, other: j.other != null),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(j.song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(j.message,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: j.state == DlState.failed && j.other == null ? pal.danger : kMuted)),
                        if (j.other != null) Padding(padding: const EdgeInsets.only(top: 6, right: 8), child: OtherVersion(job: j)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _stateIcon(DlState s, {bool other = false}) => switch (s) {
        DlState.saved => Icon(Icons.check_circle, color: kAccent, size: 20),
        DlState.failed when other => Icon(Icons.swap_horiz_rounded, color: kAccent, size: 20),
        DlState.failed => Icon(Icons.error_outline, color: pal.danger, size: 20),
        _ => SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: kAccent)),
      };
}
