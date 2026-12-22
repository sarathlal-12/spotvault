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
        .containerBackground(for: .widget) { WidgetGlow(snapshot: entry.snapshot) }
        .widgetURL(URL(string: "spotvault://open/player"))
    }
    .configurationDisplayName("Player")
    .description("The song that is playing, with buttons.")
    .supportedFamilies([.systemMedium])
  }
}

@main
struct SpotVaultWidgets: WidgetBundle {
  var body: some Widget {
    PlayerWidget()
  }
}
