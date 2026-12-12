import SwiftUI

@main
struct NavdyHUDApp: App {
    @StateObject private var hud: HUDController
    @StateObject private var search: PlaceSearch
    @StateObject private var speedCams: SpeedCamMonitor
    @StateObject private var quickPlaces: QuickPlaces
    @StateObject private var hudPrefs: HUDPreferences
    @StateObject private var walkAway: WalkAwayMonitor
    /// Answers the HUD's preference / destination requests (kept alive for the app's lifetime).
    private let sync: HUDSync

    init() {
        let hud = HUDController()
        let search = PlaceSearch()
        let places = QuickPlaces()
        let prefs = HUDPreferences()
        _hud = StateObject(wrappedValue: hud)
        _search = StateObject(wrappedValue: search)
        _speedCams = StateObject(wrappedValue: SpeedCamMonitor(hud: hud))
        _quickPlaces = StateObject(wrappedValue: places)
        _hudPrefs = StateObject(wrappedValue: prefs)
        _walkAway = StateObject(wrappedValue: WalkAwayMonitor(hud: hud))
        sync = HUDSync(hud: hud, prefs: prefs, places: places, search: search)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(hud)
                .environmentObject(search)
                .environmentObject(speedCams)
                .environmentObject(quickPlaces)
                .environmentObject(hudPrefs)
                .environmentObject(walkAway)
        }
    }
}
