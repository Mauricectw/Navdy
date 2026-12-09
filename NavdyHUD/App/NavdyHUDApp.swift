import SwiftUI

@main
struct NavdyHUDApp: App {
    @StateObject private var hud: HUDController
    @StateObject private var search = PlaceSearch()
    @StateObject private var speedCams: SpeedCamMonitor

    init() {
        let hud = HUDController()
        _hud = StateObject(wrappedValue: hud)
        _speedCams = StateObject(wrappedValue: SpeedCamMonitor(hud: hud))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(hud)
                .environmentObject(search)
                .environmentObject(speedCams)
        }
    }
}
