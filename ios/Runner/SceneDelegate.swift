import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private weak var attachedController: FlutterViewController?

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    if let controller = AppEngineHost.shared.makeViewControllerIfAvailable(for: self) {
      attachedController = controller

      let mainWindow = UIWindow(windowScene: windowScene)
      mainWindow.rootViewController = controller
      mainWindow.makeKeyAndVisible()
      window = mainWindow

      // With UIApplicationSupportsMultipleScenes enabled (required for CarPlay),
      // manually register the shared engine before forwarding connectionOptions
      // so Flutter plugins receive openURLContexts, userActivities, and lifecycle callbacks.
      _ = registerSceneLifeCycle(with: controller.engine)
      super.scene(scene, willConnectTo: session, options: connectionOptions)
      return
    }

    // Another window scene already hosts the single shared FlutterEngine (e.g.
    // a second iPadOS window). Forward any incoming URLs/activities to the active
    // scene, focus it, and dismiss this duplicate scene without detaching the engine.
    let placeholder = UIViewController()
    placeholder.view.backgroundColor = .systemBackground
    let fallbackWindow = UIWindow(windowScene: windowScene)
    fallbackWindow.rootViewController = placeholder
    fallbackWindow.makeKeyAndVisible()
    window = fallbackWindow

    if let activeDelegate = AppEngineHost.shared.activeSceneDelegate,
      let activeScene = activeDelegate.window?.windowScene
    {
      if !connectionOptions.urlContexts.isEmpty {
        activeDelegate.scene(activeScene, openURLContexts: connectionOptions.urlContexts)
      }
      for activity in connectionOptions.userActivities {
        activeDelegate.scene(activeScene, continue: activity)
      }
      UIApplication.shared.requestSceneSessionActivation(
        activeScene.session,
        userActivity: connectionOptions.userActivities.first,
        options: nil,
        errorHandler: nil
      )
    }
    UIApplication.shared.requestSceneSessionDestruction(
      session,
      options: nil,
      errorHandler: nil
    )
  }

  override func sceneDidDisconnect(_ scene: UIScene) {
    // Keep the shared FlutterEngine alive so background audio & CarPlay continue
    // uninterrupted when the phone window scene disconnects.
    if let controller = attachedController {
      super.sceneDidDisconnect(scene)
      _ = unregisterSceneLifeCycle(with: controller.engine)
      AppEngineHost.shared.detachViewController(controller, from: self)
      attachedController = nil
    }
    window = nil
  }
}
