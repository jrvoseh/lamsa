import SwiftUI

@main
struct LamsaApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
    }
}
