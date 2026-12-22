import Flutter
import ImageIO
import SwiftUI
import UIKit
import WidgetKit

/// Between the player (Dart, lib/home_widgets.dart) and the widgets.
@MainActor
final class WidgetBridge {
  static let shared = WidgetBridge()

  /// Starts the player when a widget button is pressed while the app is closed.
  var startPlayer: (() -> Void)?

  private var channel: FlutterMethodChannel?
  private var ready = false
  private var waiting: [() -> Void] = []
  private let work = DispatchQueue(label: "spotvault.widgets")

  func attach(_ messenger: FlutterBinaryMessenger) {
    ready = false
    let channel = FlutterMethodChannel(name: "spotvault/widgets", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "update":
        guard let json = call.arguments as? String else { return result(nil) }
        self.work.async {
          let ok = WidgetWriter.save(json)
          DispatchQueue.main.async {
            WidgetCenter.shared.reloadAllTimelines()
            result(ok)
          }
        }
      case "ready":
        self.ready = true
        let list = self.waiting
        self.waiting = []
        list.forEach { $0() }
        result(nil)
      #if DEBUG
      case "press":
        // For the test: the same way a widget button goes.
        let action = call.arguments as? String ?? ""
        Task { @MainActor in
          await self.run(action)
          result(nil)
        }
      case "draw":
        if #available(iOS 17.0, *) { WidgetPainter.draw(call.arguments as? String ?? "", result) } else { result(nil) }
      #endif
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Runs a button and returns when the widgets' file is up to date again.
  func run(_ action: String) async {
    if channel == nil { startPlayer?() }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      var finished = false
      let finish = {
        if finished { return }
        finished = true
        done.resume()
      }
      let send = { [weak self] in
        guard let channel = self?.channel else { return finish() }
        channel.invokeMethod("action", arguments: action) { _ in finish() }
      }
      if ready { send() } else { waiting.append(send) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 15) { finish() }
    }
  }
}

/// Writes the summary and the small pictures into the shared folder.
enum WidgetWriter {
  static func save(_ json: String) -> Bool {
    guard let folder = WidgetStore.folder, let file = WidgetStore.file,
      var s = try? JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
    else { return false }
    // From the app's cover file to the name of the small copy.
    s.cover = picture(s.cover, in: folder, glow: true)
    for i in s.top.indices { s.top[i].cover = picture(s.top[i].cover, in: folder, glow: i == 0) }
    guard let data = try? JSONEncoder().encode(s), (try? data.write(to: file, options: .atomic)) != nil else { return false }

    let keep = Set(([s.cover] + s.top.map(\.cover)).flatMap { ["cover-" + $0, "glow-" + $0] })
    for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    where (old.hasPrefix("cover-") || old.hasPrefix("glow-")) && !keep.contains(old) {
      try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
    }
    return true
  }

  /// Makes the small copy (and its glow) once per cover. Empty when there is no picture.
  private static func picture(_ path: String, in folder: URL, glow: Bool) -> String {
    guard !path.isEmpty, let info = try? FileManager.default.attributesOfItem(atPath: path) else { return "" }
    let changed = Int((info[.modificationDate] as? Date ?? .distantPast).timeIntervalSince1970)
    let size = (info[.size] as? Int) ?? 0
    var hash: UInt64 = 5381
    for b in "\(path)|\(changed)|\(size)".utf8 { hash = hash &* 33 &+ UInt64(b) }
    let name = String(hash, radix: 16)
    let cover = folder.appendingPathComponent("cover-" + name), light = folder.appendingPathComponent("glow-" + name)
    let have = FileManager.default
    if have.fileExists(atPath: cover.path), !glow || have.fileExists(atPath: light.path) { return name }
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let small = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary),
      let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.85),
      (try? jpeg.write(to: cover, options: .atomic)) != nil
    else { return "" }
    if glow, let png = makeGlow(small) { try? png.write(to: light, options: .atomic) }
    return name
  }

  /// The same sums as toneGlow in lib/ui/glass.dart (dark): the cover's colours,
  /// dark enough for white text on every cover.
  private static func makeGlow(_ image: CGImage) -> Data? {
    let n = 24
    var px = [UInt8](repeating: 255, count: n * n * 4)
    let info = CGImageAlphaInfo.noneSkipLast.rawValue
    let space = CGColorSpaceCreateDeviceRGB()
    return px.withUnsafeMutableBytes { raw -> Data? in
      guard let context = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: info) else { return nil }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
      let p = raw.bindMemory(to: UInt8.self)
      func clamp(_ v: Double) -> UInt8 { UInt8(min(max(v.rounded(), 0), 255)) }
      func linear(_ v: UInt8) -> Double {
        let c = Double(v) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
      }
      var light: [Double] = []
      for i in stride(from: 0, to: n * n * 4, by: 4) {
        let grey = 0.299 * Double(p[i]) + 0.587 * Double(p[i + 1]) + 0.114 * Double(p[i + 2])
        for c in 0..<3 { p[i + c] = clamp(grey + (Double(p[i + c]) - grey) * 1.2) }
        light.append(0.2126 * linear(p[i]) + 0.7152 * linear(p[i + 1]) + 0.0722 * linear(p[i + 2]))
      }
      light.sort()
      let bright = light[Int(Double(light.count) * 0.92)]
      let k = bright <= 0.075 ? 1 : pow(0.075 / bright, 1 / 2.2)
      for i in stride(from: 0, to: n * n * 4, by: 4) {
        p[i] = clamp(Double(p[i]) * k + 4)
        p[i + 1] = clamp(Double(p[i + 1]) * k + 3)
        p[i + 2] = clamp(Double(p[i + 2]) * k + 7)
      }
      return context.makeImage().flatMap { UIImage(cgImage: $0).pngData() }
    }
  }
}

#if DEBUG
/// Draws a widget as a picture, for the test on GitHub's Mac (nobody sees its screen).
@available(iOS 17.0, *)
@MainActor
enum WidgetPainter {
  static func draw(_ name: String, _ result: @escaping FlutterResult) {
    let s = WidgetStore.read(), now = Date()
    func home<V: View>(_ v: V, _ cover: String?, _ height: CGFloat) -> (AnyView, CGSize) {
      let size = CGSize(width: 338, height: height)
      return (
        AnyView(v.padding(16).frame(width: size.width, height: size.height).background { WidgetGlow(cover: cover) }
          .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))), size)
    }
    func lock<V: View>(_ v: V, _ width: CGFloat, _ height: CGFloat) -> (AnyView, CGSize) {
      (AnyView(v.frame(width: width, height: height).foregroundStyle(.white).background(Color(red: 0.2, green: 0.22, blue: 0.3))), CGSize(width: width, height: height))
    }
    let found: (AnyView, CGSize)?
    switch name {
    case "player": found = home(PlayerMediumView(snapshot: s, date: now), s?.cover, 158)
    case "listening": found = home(ListeningMediumView(snapshot: s, date: now), s?.top.first?.cover, 158)
    case "everything": found = home(EverythingLargeView(snapshot: s, date: now), s?.cover, 354)
    case "lock-playing": found = lock(NowPlayingLockView(snapshot: s, date: now), 160, 72)
    case "lock-today": found = lock(TodayLockView(snapshot: s, date: now), 72, 72)
    default: found = nil
    }
    guard let (view, size) = found,
      let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first
    else { return result(nil) }
    let host = UIHostingController(rootView: view.ignoresSafeArea())
    host.view.frame = CGRect(origin: CGPoint(x: 0, y: 100), size: size)
    host.view.backgroundColor = .clear
    window.addSubview(host.view)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
      let png = UIGraphicsImageRenderer(size: size).pngData { _ in
        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
      }
      host.view.removeFromSuperview()
      result(FlutterStandardTypedData(bytes: png))
    }
  }
}
#endif
