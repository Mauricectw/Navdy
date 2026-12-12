import Combine
import CoreMotion
import Foundation

/// Powers the HUD down when you park and walk away, like the original Navdy app.
///
/// The HUD normally decides on its own when the engine is off (via OBD), which doesn't work in every
/// car. The phone knows better: Core Motion reports "automotive" while driving and "walking" once you
/// leave the car. On the first confident walking report after a drive, while the HUD is still
/// connected, the app sends AccelerateShutdown(WALKING). It also stops the app's own once-a-second
/// position feed, so the phone isn't what keeps the HUD awake.
final class WalkAwayMonitor: ObservableObject {
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "power.walkAway"); apply() }
    }
    @Published private(set) var lastActivity = "—"
    @Published private(set) var available = CMMotionActivityManager.isActivityAvailable()

    private let hud: HUDController
    private let motion = CMMotionActivityManager()
    private var running = false
    private var lastDriving: Date?
    private var sentForThisDrive = false
    private var subs = Set<AnyCancellable>()
    /// Walking must follow driving within this window to count as "parked and left".
    private let window: TimeInterval = 20 * 60

    init(hud: HUDController) {
        self.hud = hud
        enabled = UserDefaults.standard.object(forKey: "power.walkAway") as? Bool ?? true
        // Only watch while a HUD is connected.
        hud.$connection.map { c -> Bool in if case .connected = c { return true }; return false }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply() }
            .store(in: &subs)
        apply()
    }

    private func apply() {
        let want = enabled && available && hud.isConnected
        if want, !running {
            running = true
            motion.startActivityUpdates(to: .main) { [weak self] a in
                guard let self, let a else { return }
                self.handle(a)
            }
        } else if !want, running {
            running = false
            motion.stopActivityUpdates()
        }
    }

    private func handle(_ a: CMMotionActivity) {
        lastActivity = a.automotive ? "開車中" : a.walking ? "步行" : a.running ? "跑步"
            : a.stationary ? "靜止" : a.cycling ? "騎車" : "未知"
        if a.automotive {
            lastDriving = Date()
            sentForThisDrive = false
            return
        }
        guard (a.walking || a.running), a.confidence != .low, !sentForThisDrive,
              let drove = lastDriving, Date().timeIntervalSince(drove) < window else { return }
        sentForThisDrive = true
        hud.note("偵測到下車步行，通知 HUD 關機")
        hud.accelerateShutdown(.walking)
    }

    /// Manual "turn the HUD off now".
    func shutdownNow() {
        hud.accelerateShutdown(.unknown)
    }
}
