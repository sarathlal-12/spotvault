import 'package:flutter/material.dart';

import 'bt_share.dart';
import 'home_widgets.dart';
import 'library_store.dart';
import 'listening.dart';
import 'lyrics_service.dart';
import 'nearby.dart';
import 'net_jam.dart';
import 'pc_link.dart';
import 'player_service.dart';
import 'sync_service.dart';
import 'ui/other_version.dart';

/// App-wide services, created once in main().
final LibraryStore store = LibraryStore();
final SyncService syncService = SyncService(store);
final ListenHistory listenHistory = ListenHistory(store);
final PlayerService playerService = PlayerService(store)..history = listenHistory;
final HomeWidgets homeWidgets = HomeWidgets(playerService, store, listenHistory);
final PcLink pcLink = PcLink(store, syncService)
  ..afterSync = playerService.refreshAfterSync
  ..onReady = playerService.playNext
  ..onOtherVersion = announceOtherVersion;

final LyricsService lyricsService = LyricsService(store);
final NearbyService nearbyService = NearbyService(store, playerService);
final BtShareService btShare = BtShareService(store, nearbyService);
final NetJamService netJam = NetJamService(store, playerService, pcLink, nearbyService);

/// Lets services show dialogs (incoming shares, Jam join requests).
final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

/// Lets any screen jump to a bottom-nav tab (0 Home, 1 Search, 2 Studio, 3 Sync).
final ValueNotifier<int> currentTab = ValueNotifier<int>(0);

/// "Add songs from the web" on a playlist: Search saves straight into this folder.
final ValueNotifier<String?> searchTarget = ValueNotifier<String?>(null);

// ---------------------------------------------------------------------------
// "Crimson" palette: forest-green night, charcoal panels, crimson red and
// sage green, in a dark and a light (ivory) version.
// ---------------------------------------------------------------------------
class Palette {
  final bool dark;
  final Color bg, surface, card, raised, text, muted, accent, line, track, glass, orbA, orbB;
  const Palette({
    required this.dark,
    required this.bg,
    required this.surface,
    required this.card,
    required this.raised,
    required this.text,
    required this.muted,
    required this.accent,
    required this.line,
    required this.track,
    required this.glass,
    required this.orbA,
    required this.orbB,
  });

  /// Errors: crimson that reads on both themes.
  Color get danger => dark ? (isGlass ? const Color(0xFFFFB3AC) : const Color(0xFFF0605A)) : const Color(0xFFA31C1B);
}

const Palette kDarkPalette = Palette(
  dark: true,
  bg: Color(0xFF06110C), // forest green
  surface: Color(0xFF171717), // charcoal black
  card: Color(0xFF1F2421),
  raised: Color(0xFF262B28),
  text: Color(0xFFF2EFE8),
  muted: Color(0xFFA3ADA7),
  accent: Color(0xFFF0605A), // crimson, lightened for text on dark
  line: Color(0x17FFFFFF),
  track: Color(0x1FFFFFFF),
  glass: Color(0x0DFFFFFF),
  orbA: Color(0x80A31C1B),
  orbB: Color(0x403C6E58),
);

const Palette kLightPalette = Palette(
  dark: false,
  bg: Color(0xFFF4F1EA), // ivory
  surface: Color(0xFFFFFFFF),
  card: Color(0xFFE8E2D6),
  raised: Color(0xFFFFFFFF),
  text: Color(0xFF06110C),
  muted: Color(0xFF4F5A54),
  accent: Color(0xFFA31C1B),
  line: Color(0x1A06110C),
  track: Color(0xFFE2DCCF),
  glass: Color(0xB3FFFFFF),
  orbA: Color(0x47E8A8A0),
  orbB: Color(0x4DBED8C8),
);

/// Brand colours that stay the same in both themes.
/// (Names kept from the first design so every screen picks up the new skin.)
// In the Cloud and Glass looks these become ink (black on light, white on dark).
Color get kViolet => isInk ? kInk : const Color(0xFFA31C1B); // crimson red: buttons, fills, glow
Color get kEmber => isInk ? kInk : const Color(0xFFD9443F); // brighter crimson for gradients
/// Cloud's and Glass's button colour, and the colour of text and icons on it.
Color get kInk => isGlass ? pal.text : pal.dark ? const Color(0xFFECEBE7) : const Color(0xFF111111);
Color get kOnInk => isGlass ? pal.bg : isCloud ? (pal.dark ? const Color(0xFF111111) : const Color(0xFFF2F1ED)) : Colors.white;
const Color kCyan = Color(0xFF9CC5B0); // sage green: second accent
const Color kForest = Color(0xFF2F6B52); // deep green for glows
const Color kPink = Color(0xFFF0605A); // likes and Moments
const Color kDanger = Color(0xFFF43F5E);
/// Crimson gradient (Crimson look) or a flat crimson accent (Minimal look).
LinearGradient get kBrandGradient => isInk
    ? LinearGradient(colors: [kInk, kInk])
    : isMinimal ? const LinearGradient(colors: [Color(0xFFD63A35), Color(0xFFD63A35)]) : LinearGradient(colors: [kViolet, kEmber]);

/// Serif display type, like the brand headline. System fonts only, so the
/// app works offline: Georgia on iPhone, the system serif on Android.
const String kDisplayFont = 'Georgia';
const List<String> kDisplayFallback = ['serif', 'Noto Serif', 'Times New Roman'];

// ---------------------------------------------------------------------------
// "Minimal" palette (2.0): calm grey and black, crimson only as an accent.
// ---------------------------------------------------------------------------
const Palette kMinimalDark = Palette(
  dark: true,
  bg: Color(0xFF0E0E0F),
  surface: Color(0xFF1C1C1E),
  card: Color(0xFF232325),
  raised: Color(0xFF2A2A2D),
  text: Color(0xFFF2EFE8),
  muted: Color(0xFFA09C96),
  accent: Color(0xFFF0605A),
  line: Color(0x1FFFFFFF),
  track: Color(0x26FFFFFF),
  glass: Color(0x0FFFFFFF),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

const Palette kMinimalLight = Palette(
  dark: false,
  bg: Color(0xFFECEAE6),
  surface: Color(0xFFFFFFFF),
  card: Color(0xFFE2DFDA),
  raised: Color(0xFFFFFFFF),
  text: Color(0xFF111111),
  muted: Color(0xFF66635E),
  accent: Color(0xFFC42F2A),
  line: Color(0x1A000000),
  track: Color(0xFFDCD8D2),
  glass: Color(0xB3FFFFFF),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

// ---------------------------------------------------------------------------
// "Cloud" palette (2.2.1): soft grey, black pill buttons, wavy covers.
// The dark version is charcoal with off-white pills.
// ---------------------------------------------------------------------------
const Palette kCloudLight = Palette(
  dark: false,
  bg: Color(0xFFDEDDD9),
  surface: Color(0xFFF2F1ED),
  card: Color(0xFFE9E8E4),
  raised: Color(0xFFF2F1ED),
  text: Color(0xFF111111),
  muted: Color(0xFF55544F),
  accent: Color(0xFF111111),
  line: Color(0xFFC4C3BE),
  track: Color(0xFFCDCCC7),
  glass: Color(0xB3F2F1ED),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

const Palette kCloudDark = Palette(
  dark: true,
  bg: Color(0xFF1B1B1A),
  surface: Color(0xFF262624),
  card: Color(0xFF2C2C2A),
  raised: Color(0xFF323230),
  text: Color(0xFFECEBE7),
  muted: Color(0xFFA9A8A3),
  accent: Color(0xFFECEBE7),
  line: Color(0xFF42423F),
  track: Color(0xFF3A3A37),
  glass: Color(0x0FFFFFFF),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

// ---------------------------------------------------------------------------
// "Glass" palette (3.0): see-through white panels over the glow of the cover
// (ui/glass.dart). `bg` is the solid colour under the glow and on buttons.
// ---------------------------------------------------------------------------
const Palette kGlassDark = Palette(
  dark: true,
  bg: Color(0xFF17131C),
  surface: Color(0x24FFFFFF),
  card: Color(0x2EFFFFFF),
  raised: Color(0xFF2E2638),
  text: Color(0xFFFFFFFF),
  muted: Color(0xD6FFFFFF),
  accent: Color(0xFFFFFFFF),
  line: Color(0x33FFFFFF),
  track: Color(0x3DFFFFFF),
  glass: Color(0x24FFFFFF),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

const Palette kGlassLight = Palette(
  dark: false,
  bg: Color(0xFFF6F2FA),
  surface: Color(0x8FFFFFFF),
  card: Color(0x9EFFFFFF),
  raised: Color(0xFFFFFFFF),
  text: Color(0xFF17131C),
  muted: Color(0xFF453F4E),
  accent: Color(0xFF17131C),
  line: Color(0xBFFFFFFF),
  track: Color(0x2E17131C),
  glass: Color(0x8FFFFFFF),
  orbA: Color(0x00000000),
  orbB: Color(0x00000000),
);

/// The theme in use. Changing it repaints the whole app (see main.dart).
final ValueNotifier<bool> darkMode = ValueNotifier<bool>(true);

/// 'crimson' (the 1.x look), 'minimal' (2.0's calm look), 'cloud' (2.2.1) or 'glass' (3.0).
final ValueNotifier<String> themeStyle = ValueNotifier<String>('minimal');
/// Cloud and Glass build on the Minimal layouts, so they count as minimal too.
bool get isMinimal => themeStyle.value != 'crimson';
bool get isCloud => themeStyle.value == 'cloud';
bool get isGlass => themeStyle.value == 'glass';

/// Looks whose buttons are plain ink pills instead of crimson.
bool get isInk => isCloud || isGlass;

/// Behind a page: nothing in the Glass look, where the glow shows through.
Color get kPage => isGlass ? Colors.transparent : pal.bg;

/// Sheets, dialogs and menus: always solid.
Color get kSheet => isGlass ? (pal.dark ? const Color(0xFF2A2233) : const Color(0xFFF6F2FA)) : pal.surface;

/// Shuffle and repeat when they are on.
Color get kToggleOn => isGlass ? pal.text : const Color(0xFFE0403B);

Palette paletteFor(bool dark, String style) => style == 'crimson'
    ? (dark ? kDarkPalette : kLightPalette)
    : style == 'cloud'
        ? (dark ? kCloudDark : kCloudLight)
        : style == 'glass'
        ? (dark ? kGlassDark : kGlassLight)
        : (dark ? kMinimalDark : kMinimalLight);
Palette get pal => paletteFor(darkMode.value, themeStyle.value);

/// Morning, afternoon or evening.
String greeting() {
  final h = DateTime.now().hour;
  return h < 5 ? 'Good night' : h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
}

// Short names used across the screens; they follow the current theme.
Color get kAccent => pal.accent;
Color get kBg => pal.bg;
Color get kSurface => pal.surface;
Color get kCard => pal.card;
Color get kRaised => pal.raised;
Color get kMuted => pal.muted;
Color get kText => pal.text;
Color get kLine => pal.line;
