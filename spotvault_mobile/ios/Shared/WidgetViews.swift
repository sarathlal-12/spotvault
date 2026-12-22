import SwiftUI
import WidgetKit

// The widgets' looks. Also compiled into the app, so a debug build can draw them for a test.

/// The cover's glow, like the Glass look.
struct WidgetGlow: View {
  let snapshot: WidgetSnapshot?

  var body: some View {
    if let image = WidgetStore.image(snapshot.map { "glow-" + $0.cover } ?? "") {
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

  var body: some View {
    Button(intent: PlayerAction(action)) {
      Image(systemName: icon)
        .font(.system(size: 16, weight: .bold))
        .foregroundStyle(filled ? Color(red: 0.09, green: 0.075, blue: 0.11) : .white)
        .frame(width: 40, height: 40)
        .background(Circle().fill(.white.opacity(filled ? 1 : 0.18)))
        .frame(maxWidth: .infinity)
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
