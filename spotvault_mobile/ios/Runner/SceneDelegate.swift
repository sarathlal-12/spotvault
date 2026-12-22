import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // The window is made here instead of by the storyboard key in Info.plist: when a
  // widget button already started the player in the background, the screen joins
  // that player. A second one would play and save at the same time.
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    if window == nil, let windowScene = scene as? UIWindowScene {
      let window = UIWindow(windowScene: windowScene)
      if let engine = (UIApplication.shared.delegate as? AppDelegate)?.backgroundEngine {
        engine.viewController = nil
        window.rootViewController = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
      } else {
        window.rootViewController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController()
      }
      self.window = window
      window.makeKeyAndVisible()
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
