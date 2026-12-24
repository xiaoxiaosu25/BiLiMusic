import Flutter
import UIKit

/// Owns the single shared [FlutterEngine] across the main iOS UIWindowScene and
/// the CarPlay CPTemplateApplicationScene so cold-starting from CarPlay reuses
/// the exact same Dart isolate, SQLite library, and audio playback engine.
final class AppEngineHost {
  static let shared = AppEngineHost()

  private(set) var engine: FlutterEngine?
  private var pluginsRegistered = false
  private(set) weak var activeSceneDelegate: SceneDelegate?

  private init() {}

  @discardableResult
  func ensureEngine() -> FlutterEngine {
    assert(Thread.isMainThread, "AppEngineHost.ensureEngine() must be called on the main thread")
    if let existing = engine {
      return existing
    }
    let created = FlutterEngine(
      name: "bilimusic_shared_engine",
      project: nil,
      allowHeadlessExecution: true
    )
    created.run()
    if !pluginsRegistered {
      GeneratedPluginRegistrant.register(with: created)
      pluginsRegistered = true
    }
    CarPlayBridge.shared.attach(messenger: created.binaryMessenger)
    engine = created
    return created
  }

  /// Creates a [FlutterViewController] bound to the shared [FlutterEngine] if no
  /// other live [UIWindowScene] currently owns it. Returns `nil` when another
  /// connected window scene is already hosting the engine (e.g. iPadOS Split
  /// View), preventing the active window from losing its viewController.
  func makeViewControllerIfAvailable(for sceneDelegate: SceneDelegate) -> FlutterViewController? {
    let sharedEngine = ensureEngine()
    if let existing = sharedEngine.viewController {
      if existing.viewIfLoaded?.window?.windowScene != nil {
        return nil
      }
      sharedEngine.viewController = nil
    }
    activeSceneDelegate = sceneDelegate
    return FlutterViewController(engine: sharedEngine, nibName: nil, bundle: nil)
  }

  func detachViewController(
    _ controller: FlutterViewController,
    from sceneDelegate: SceneDelegate
  ) {
    if engine?.viewController === controller {
      engine?.viewController = nil
    }
    if activeSceneDelegate === sceneDelegate {
      activeSceneDelegate = nil
    }
  }
}
