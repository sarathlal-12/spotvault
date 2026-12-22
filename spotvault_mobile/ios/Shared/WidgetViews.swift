import SwiftUI
import WidgetKit

// The widgets' looks. Also compiled into the app, so a debug build can draw them for a test.

/// The cover's glow, like the Glass look.
struct WidgetGlow: View {
  let cover: String?

  var body: some View {
    if let image = WidgetStore.image((cover ?? "").isEmpty ? "" : "glow-" + cover!) {
      // Stays in its frame however large the picture is drawn.
      Color.clear.overlay(Image(uiImage: image).resizable().interpolation(.high).scaledToFill().scaleEffect(1.15)).clipped()
    } else {
      LinearGradient(
        colors: [Color(red: 0.145, green: 0.165, blue: 0.40), Color(red: 0.314, green: 0.188, blue: 0.478), Color(red: 0.341, green: 0.145, blue: 0.259)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }
}

struct WidgetCover: View {
  let name: String
  var size: CGFloat = 62

  var body: some View {
    Group {
      if let image = WidgetStore.image(name.isEmpty ? "" : "cover-" + name) {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        ZStack {
          Color.white.opacity(0.18)
          Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    .accessibilityHidden(true)
  }
}

@available(iOS 17.0, *)
struct WidgetButton: View {
  let icon: String
  let label: String
  let action: String
  var filled = false
  /// In a row of buttons they share the width.
  var spread = true

  var body: some View {
    Button(intent: PlayerAction(action)) {
      Image(systemName: icon)
        .font(.system(size: 16, weight: .bold))
        .foregroundStyle(filled ? Color(red: 0.09, green: 0.075, blue: 0.11) : .white)
        .frame(width: 40, height: 40)
        .background(Circle().fill(.white.opacity(filled ? 1 : 0.18)))
        .frame(maxWidth: spread ? .infinity : nil)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// The progress line: iOS moves it by itself while a song plays.
@available(iOS 17.0, *)
struct WidgetProgress: View {
  let snapshot: WidgetSnapshot
  let date: Date

  var body: some View {
    Group {
      if snapshot.len > 0, snapshot.isPlaying(date) {
        ProgressView(timerInterval: snapshot.began...snapshot.ends, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
      } else {
        ProgressView(value: snapshot.progress)
      }
    }
    .progressViewStyle(.linear)
    .tint(.white)
    .accessibilityHidden(true)
  }
}

/// 2. Player, medium: like, previous, play, next.
@available(iOS 17.0, *)
struct PlayerMediumView: View {
  let snapshot: WidgetSnapshot?
  let date: Date

  var body: some View {
    if let s = snapshot, !s.title.isEmpty {
      let playing = s.isPlaying(date)
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          WidgetCover(name: s.cover, size: 58)
          VStack(alignment: .leading, spacing: 2) {
            Text(s.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
            Text(s.artist).font(.system(size: 13)).opacity(0.85).lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        Spacer(minLength: 6)
        WidgetProgress(snapshot: s, date: date)
        Spacer(minLength: 6)
        HStack(spacing: 0) {
          if s.canLike {
            WidgetButton(icon: s.liked ? "heart.fill" : "heart", label: s.liked ? "Unlike" : "Like", action: "like")
          }
          WidgetButton(icon: "backward.end.fill", label: "Previous", action: "previous")
          WidgetButton(icon: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play", action: "toggle", filled: true)
          WidgetButton(icon: "forward.end.fill", label: "Next", action: "next")
        }
      }
      .foregroundStyle(.white)
    } else {
      WidgetEmpty()
    }
  }
}

/// Seven bars, the longest day in white.
struct WidgetBars: View {
  let week: [Int]

  var body: some View {
    let most = max(week.max() ?? 0, 1)
    GeometryReader { box in
      HStack(alignment: .bottom, spacing: 5) {
        ForEach(Array(week.enumerated()), id: \.offset) { _, ms in
          RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(.white.opacity(ms == most ? 1 : 0.36))
            .frame(height: max(4, box.size.height * CGFloat(ms) / CGFloat(most)))
        }
      }
      .frame(maxHeight: .infinity, alignment: .bottom)
    }
    .accessibilityHidden(true)
  }
}

struct WidgetWeekTime: View {
  let week: [Int]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Last 7 days").font(.system(size: 12)).opacity(0.85)
      Text(WidgetSnapshot.time(week.reduce(0, +))).font(.system(size: 28, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
    }
  }
}

struct WidgetTopSong: View {
  let song: WidgetSnapshot.Song
  var artist = false

  var body: some View {
    let plays = song.plays == 1 ? "1 play" : "\(song.plays) plays"
    HStack(spacing: 10) {
      WidgetCover(name: song.cover, size: 36)
      VStack(alignment: .leading, spacing: 1) {
        Text(song.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        Text(artist && !song.artist.isEmpty ? "\(song.artist) · \(plays)" : plays).font(.system(size: 12)).opacity(0.85).lineLimit(1)
      }
      Spacer(minLength: 0)
    }
  }
}

/// 4. Listening, medium: the week and its top three songs.
struct ListeningMediumView: View {
  let snapshot: WidgetSnapshot?
  let date: Date

  var body: some View {
    let s = snapshot ?? WidgetSnapshot(), week = s.week(date)
    HStack(spacing: 18) {
      VStack(alignment: .leading, spacing: 10) {
        WidgetWeekTime(week: week)
        WidgetBars(week: week)
      }
      .frame(maxWidth: .infinity)
      VStack(alignment: .leading, spacing: 0) {
        if s.top.isEmpty {
          Text("Your top songs show up here").font(.system(size: 13)).opacity(0.85)
        }
        ForEach(Array(s.top.prefix(3).enumerated()), id: \.offset) { i, song in
          if i > 0 { Spacer(minLength: 4) }
          WidgetTopSong(song: song)
        }
      }
      .frame(maxWidth: .infinity)
    }
    .foregroundStyle(.white)
  }
}

/// 5. Everything, large: the player on top, the week below.
@available(iOS 17.0, *)
struct EverythingLargeView: View {
  let snapshot: WidgetSnapshot?
  let date: Date

  var body: some View {
    let s = snapshot ?? WidgetSnapshot(), week = s.week(date), playing = s.isPlaying(date)
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        WidgetCover(name: s.cover, size: 58)
        VStack(alignment: .leading, spacing: 2) {
          Text(s.title.isEmpty ? "Play a song in SpotVault" : s.title).font(.system(size: 17, weight: .bold)).lineLimit(s.title.isEmpty ? 2 : 1)
          if !s.artist.isEmpty { Text(s.artist).font(.system(size: 13)).opacity(0.85).lineLimit(1) }
        }
        Spacer(minLength: 0)
        if !s.title.isEmpty {
          WidgetButton(icon: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play", action: "toggle", filled: true, spread: false)
          WidgetButton(icon: "forward.end.fill", label: "Next", action: "next", spread: false)
        }
      }
      WidgetProgress(snapshot: s, date: date).padding(.vertical, 14)
      Link(destination: URL(string: "spotvault://open/listening")!) {
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .bottom, spacing: 18) {
            WidgetWeekTime(week: week).frame(maxWidth: .infinity, alignment: .leading)
            WidgetBars(week: week).frame(maxWidth: .infinity)
          }
          .frame(maxHeight: .infinity)
          if s.top.isEmpty {
            Text("Your top songs show up here").font(.system(size: 13)).opacity(0.85)
          }
          ForEach(Array(s.top.prefix(3).enumerated()), id: \.offset) { _, song in WidgetTopSong(song: song, artist: true) }
        }
        .contentShape(Rectangle())
      }
    }
    .foregroundStyle(.white)
  }
}

/// 7. Lock Screen: now playing. iPhone gives it its colour.
@available(iOS 17.0, *)
struct NowPlayingLockView: View {
  let snapshot: WidgetSnapshot?
  let date: Date

  var body: some View {
    let s = snapshot ?? WidgetSnapshot()
    VStack(alignment: .leading, spacing: 3) {
      Text(s.title.isEmpty ? "SpotVault" : s.title).font(.headline).lineLimit(1).widgetAccentable()
      Text(s.title.isEmpty ? "Play a song" : s.artist).font(.subheadline).opacity(0.85).lineLimit(1)
      if !s.title.isEmpty { WidgetProgress(snapshot: s, date: date) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// 9. Lock Screen: minutes today.
@available(iOS 17.0, *)
struct TodayLockView: View {
  let snapshot: WidgetSnapshot?
  let date: Date

  var body: some View {
    let ms = (snapshot ?? WidgetSnapshot()).week(date).last ?? 0, short = ms < 3_600_000
    ZStack {
      AccessoryWidgetBackground()
      VStack(spacing: 0) {
        Text(short ? "\(ms / 60000)" : WidgetSnapshot.time(ms))
          .font(.system(size: short ? 22 : 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6).widgetAccentable()
        Text(short ? "min today" : "today").font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
      }
      .padding(.horizontal, 5)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Listened today: \(WidgetSnapshot.time(ms))")
  }
}

struct WidgetEmpty: View {
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: "music.note").font(.system(size: 24, weight: .semibold))
      Text("Play a song in SpotVault").font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
    }
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
