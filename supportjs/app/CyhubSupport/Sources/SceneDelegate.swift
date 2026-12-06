// Cyhub Support -- UIScene lifecycle.
//
// iOS 27 requires scene-lifecycle adoption. We build the window here and route
// to the agent reader-bot or the user chat client based on the launch mode.

import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: windowScene)
        switch AppConfig.shared.mode {
        case .agent:
            w.rootViewController = AgentViewController()
        case .user:
            w.rootViewController = UserViewController()
        }
        w.makeKeyAndVisible()
        self.window = w
    }
}
