import SwiftUI
import WidgetKit

struct WidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetSnapshot?
}

struct WidgetProvider: TimelineProvider {
  func placeholder(in context: Context) -> WidgetEntry { WidgetEntry(date: Date(), snapshot: nil) }

  func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
    completion(WidgetEntry(date: Date(), snapshot: WidgetStore.read()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
    let now = Date(), snapshot = WidgetStore.read()
    var entries = [WidgetEntry(date: now, snapshot: snapshot)]
    // If the app never says more, the widget stops showing "playing" when the song is over.
    if let s = snapshot, s.len > 0, s.isPlaying(now) {
      entries.append(WidgetEntry(date: s.ends, snapshot: s))
    }
    // The days move on at midnight.
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
    completion(Timeline(entries: entries, policy: .after(tomorrow.addingTimeInterval(5))))
  }
}

struct PlayerWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SpotVaultPlayer", provider: WidgetProvider()) { entry in
      PlayerMediumView(snapshot: entry.snapshot, date: entry.date)
        .containerBackground(for: .widget) { WidgetGlow(cover: entry.snapshot?.cover) }
        .widgetURL(URL(string: "spotvault://open/player"))
    }
    .configurationDisplayName("Player")
    .description("The song that is playing, with buttons.")
    .supportedFamilies([.systemMedium])
  }
}

struct ListeningWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SpotVaultListening", provider: WidgetProvider()) { entry in
      ListeningMediumView(snapshot: entry.snapshot, date: entry.date)
        .containerBackground(for: .widget) { WidgetGlow(cover: entry.snapshot?.top.first?.cover) }
        .widgetURL(URL(string: "spotvault://open/listening"))
    }
    .configurationDisplayName("Your listening")
    .description("Your last 7 days and your top three songs.")
    .supportedFamilies([.systemMedium])
  }
}

struct EverythingWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SpotVaultEverything", provider: WidgetProvider()) { entry in
      EverythingLargeView(snapshot: entry.snapshot, date: entry.date)
        .containerBackground(for: .widget) { WidgetGlow(cover: entry.snapshot?.cover) }
        .widgetURL(URL(string: "spotvault://open/player"))
    }
    .configurationDisplayName("Player and listening")
    .description("The song that is playing, and your week below it.")
    .supportedFamilies([.systemLarge])
  }
}

struct NowPlayingLockWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SpotVaultNowPlayingLock", provider: WidgetProvider()) { entry in
      NowPlayingLockView(snapshot: entry.snapshot, date: entry.date)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(URL(string: "spotvault://open/player"))
    }
    .configurationDisplayName("Now playing")
    .description("The song that is playing.")
    .supportedFamilies([.accessoryRectangular])
  }
}

struct TodayLockWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SpotVaultTodayLock", provider: WidgetProvider()) { entry in
      TodayLockView(snapshot: entry.snapshot, date: entry.date)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(URL(string: "spotvault://open/listening"))
    }
    .configurationDisplayName("Minutes today")
    .description("How long you listened today.")
    .supportedFamilies([.accessoryCircular])
  }
}

@main
struct SpotVaultWidgets: WidgetBundle {
  var body: some Widget {
    PlayerWidget()
    ListeningWidget()
    EverythingWidget()
    NowPlayingLockWidget()
    TodayLockWidget()
  }
}
