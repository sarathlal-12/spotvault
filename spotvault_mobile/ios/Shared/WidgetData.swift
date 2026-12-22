import AppIntents
import Foundation
import UIKit

// Compiled into the app and into the widget extension. The app writes, the widgets read.

/// What the widgets show (see lib/home_widgets.dart).
struct WidgetSnapshot: Codable {
  struct Song: Codable {
    var title = ""
    var artist = ""
    var plays = 0
    var cover = ""
  }

  var title = ""
  var artist = ""
  var cover = ""
  var canLike = false
  var liked = false
  var playing = false
  var pos = 0.0
  var len = 0.0
  var speed = 1.0
  var at = 0.0
  var days: [String: Int] = [:]
  var top: [Song] = []

  /// The clock time at which the song began (moved by pauses and jumps).
  var began: Date { Date(timeIntervalSince1970: (at - pos / max(speed, 0.1)) / 1000) }
  var ends: Date { began.addingTimeInterval(len / max(speed, 0.1) / 1000) }

  /// False once the song must be over: the app was closed without a word.
  func isPlaying(_ date: Date) -> Bool { playing && (len <= 0 || date < ends) }
  var progress: Double { len > 0 ? min(max(pos / len, 0), 1) : 0 }
}

/// The folder the app and the widgets share.
enum WidgetStore {
  static let group = "group.com.spotvault.app.spotvaultMobile"

  /// AltStore adds its own ending to the group's name and lists it in Info.plist.
  static let folder: URL? = {
    let given = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
    let name = given.first { $0.hasPrefix(group) } ?? group
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name)
  }()

  static var file: URL? { folder?.appendingPathComponent("widgets.json") }

  static func read() -> WidgetSnapshot? {
    guard let file, let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
  }

  static func image(_ name: String) -> UIImage? {
    guard !name.isEmpty, let folder else { return nil }
    return UIImage(contentsOfFile: folder.appendingPathComponent(name).path)
  }
}

/// Filled in by the app (WidgetBridge.swift). Empty in the widget extension.
@MainActor
enum WidgetCommands {
  static var run: ((String) async -> Void)?
}

/// A widget button. iOS runs it in the app, which it starts in the background if needed.
@available(iOS 17.0, *)
struct PlayerAction: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "SpotVault player"
  static var isDiscoverable: Bool = false

  @Parameter(title: "Action")
  var action: String

  init() { action = "toggle" }
  init(_ action: String) { self.action = action }

  @MainActor
  func perform() async throws -> some IntentResult {
    await WidgetCommands.run?(action)
    return .result()
  }
}
