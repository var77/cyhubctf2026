// Cyhub Support -- app entry point.
//
// A plain UIKit app (no storyboard) using the UIScene lifecycle, which iOS 27
// requires. The window + root view controller are created in SceneDelegate; the
// launch mode (agent reader-bot vs user chat client) decides which root runs.

import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions
                     launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration",
                             sessionRole: connectingSceneSession.role)
    }
}
