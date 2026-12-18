import SwiftUI

@main
struct ProLensApp: App {
    @StateObject private var camera = CameraService()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .environmentObject(camera)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
