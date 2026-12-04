import UIKit
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func sceneWillResignActive(_ scene: UIScene) { UIApplication.shared.isIdleTimerDisabled = false }
    func sceneDidBecomeActive(_ scene: UIScene) { (window?.rootViewController as? WorkspaceController)?.updateIdleTimer() }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene), controller = WorkspaceController()
        window.rootViewController = controller; window.makeKeyAndVisible(); self.window = window
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
        for context in options.urlContexts { controller.importDocument(context.url) }
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        for context in contexts { (window?.rootViewController as? WorkspaceController)?.importDocument(context.url) }
    }
}
