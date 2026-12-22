import 'package:flutter/material.dart';

import '../app_state.dart';
import '../pc_link.dart';

/// Tells the user, on any screen, that a song couldn't be downloaded but
/// another version of it was found.
void announceOtherVersion(DlJob job) {
  final context = navKey.currentContext;
  if (context == null) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text('"${job.song.title}" can\'t be downloaded. Found another version.'),
      action: SnackBarAction(label: 'Listen', onPressed: () => showOtherVersion(job)),
    ));
}

/// A sheet with the other version: hear it, then save it or leave it.
Future<void> showOtherVersion(DlJob job) async {
  final context = navKey.currentContext;
  if (context == null || job.other == null) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Another version', style: TextStyle(color: kText, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('"${job.song.title}" can\'t be downloaded. Listen to this one and save it if you like it.', style: TextStyle(color: kMuted, fontSize: 13)),
          const SizedBox(height: 14),
          OtherVersion(job: job, onSaved: () => Navigator.pop(ctx)),
        ]),
      ),
    ),
  );
  if (job.other != null && playerService.previewing && playerService.previewKey == job.other!.url) await playerService.stopPreview();
}

/// The found version, with Listen and Download buttons.
class OtherVersion extends StatefulWidget {
  final DlJob job;
  final VoidCallback? onSaved;
  const OtherVersion({super.key, required this.job, this.onSaved});

  @override
  State<OtherVersion> createState() => _OtherVersionState();
}

class _OtherVersionState extends State<OtherVersion> {
  bool _loading = false;

  Future<void> _listen(OnlineSong s) async {
    if (playerService.previewing && playerService.previewKey == s.url) {
      await playerService.stopPreview();
      return;
    }
    setState(() => _loading = true);
    try {
      await playerService.playPreview(await pcLink.previewUri(s), key: s.url, title: s.title, artist: s.artist, artUrl: s.thumb);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't play this version. Try again.")));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.job.other!;
    return ListenableBuilder(
      listenable: playerService,
      builder: (context, _) {
        final on = playerService.previewing && playerService.previewKey == s.url;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText)),
          Text([s.artist, s.duration].where((x) => x.isNotEmpty).join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: kMuted)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: _loading ? null : () => _listen(s),
              icon: _loading
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: kAccent))
                  : Icon(on ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
              label: Text(on ? 'Stop' : 'Listen'),
            ),
            FilledButton.icon(
              onPressed: () {
                pcLink.saveOther(widget.job);
                widget.onSaved?.call();
              },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download'),
            ),
          ]),
        ]);
      },
    );
  }
}
