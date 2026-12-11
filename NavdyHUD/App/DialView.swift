import NavdyWire
import SwiftUI
import UIKit

/// Virtual Navdy Dial: everything the physical dial does, sent as DialSimulationEvent,
/// plus one-tap shortcuts to HUD screens (ShowScreen).
///
/// Real dial reference: turn = move through menus / zoom, click = select (on the map: open menu),
/// double click = map ↔ dashboard, 4 clicks = brightness, long press = voice / place search.
struct DialView: View {
    @EnvironmentObject private var hud: HUDController
    @Environment(\.dismiss) private var dismiss

    @State private var lastAngle: Double?
    @State private var accumulated: Double = 0
    @State private var rotation: Double = 0
    @State private var pressed = false

    private let stepDegrees: Double = 24
    private let tick = UISelectionFeedbackGenerator()
    private let thump = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if !hud.isConnected {
                        Label("HUD 尚未連線", systemImage: "antenna.radiowaves.left.and.right.slash")
                            .foregroundStyle(.red)
                    }
                    Group {
                    dial
                    HStack(spacing: 12) {
                        stepButton("chevron.left", "左轉") { turn(.leftTurn) }
                        actionButton("雙擊", "地圖／儀表") { clicks(2) }
                        actionButton("四擊", "亮度") { clicks(4) }
                        stepButton("chevron.right", "右轉") { turn(.rightTurn) }
                    }
                    shortcuts
                    }
                    .disabled(!hud.isConnected)
                    .opacity(hud.isConnected ? 1 : 0.4)
                    Text("轉動外圈＝旋鈕左右轉（選單移動、地圖縮放）；點中間＝按下；按住中間＝長按（語音／地點搜尋）。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding()
            }
            .navigationTitle("遙控旋鈕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear { tick.prepare(); thump.prepare() }
        }
    }

    // MARK: Dial

    private var dial: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: [.gray.opacity(0.55), .gray.opacity(0.25), .gray.opacity(0.55)],
                                          center: .center))
                ForEach(0..<15) { i in
                    Capsule().fill(.secondary)
                        .frame(width: 3, height: size * 0.06)
                        .offset(y: -size * 0.43)
                        .rotationEffect(.degrees(Double(i) * stepDegrees))
                }
                .rotationEffect(.degrees(rotation))
                Circle()
                    .fill(pressed ? Color.accentColor.opacity(0.8) : Color(.secondarySystemBackground))
                    .frame(width: size * 0.5, height: size * 0.5)
                    .overlay(Text("按下").font(.title3.bold()))
                    .shadow(radius: pressed ? 1 : 4)
                    .onTapGesture { click() }
                    .onLongPressGesture(minimumDuration: 0.6, perform: { longClick() },
                                        onPressingChanged: { pressed = $0 })
            }
            .frame(width: size, height: size)
            .position(center)
            .contentShape(Circle())
            .gesture(ringDrag(center: center, innerRadius: size * 0.25))
        }
        .frame(height: 280)
    }

    private func ringDrag(center: CGPoint, innerRadius: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                let dx = v.location.x - center.x, dy = v.location.y - center.y
                guard hypot(dx, dy) > innerRadius else { return }   // drags on the button don't turn
                let angle = atan2(dy, dx) * 180 / .pi
                if let last = lastAngle {
                    var delta = angle - last
                    if delta > 180 { delta -= 360 }
                    if delta < -180 { delta += 360 }
                    accumulated += delta
                    rotation += delta
                    while accumulated >= stepDegrees { accumulated -= stepDegrees; turn(.rightTurn) }
                    while accumulated <= -stepDegrees { accumulated += stepDegrees; turn(.leftTurn) }
                }
                lastAngle = angle
            }
            .onEnded { _ in lastAngle = nil; accumulated = 0 }
    }

    // MARK: Shortcuts

    private let screens: [(String, String, ShowScreen.Screen)] = [
        ("主選單", "list.bullet", .mainMenu),
        ("返回", "arrow.uturn.backward", .back),
        ("地圖", "map", .hybridMap),
        ("儀表板", "gauge.with.dots.needle.50percent", .dashboard),
        ("最愛地點", "star", .favoritePlaces),
        ("建議地點", "clock.arrow.circlepath", .recommendedPlaces),
        ("音樂", "music.note", .music),
        ("亮度", "sun.max", .brightness),
        ("HUD 設定", "gearshape", .settings),
        ("旋鈕配對", "dial.low", .dialPairing),
    ]

    private var shortcuts: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(screens, id: \.0) { title, icon, screen in
                Button { thump.impactOccurred(); hud.show(screen) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: icon).font(.title3)
                        Text(title).font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func stepButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title2.bold())
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
    }

    private func actionButton(_ title: String, _ subtitle: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(subtitle).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
    }

    // MARK: Actions

    private func turn(_ a: DialSimulationEvent.Action) {
        tick.selectionChanged()
        hud.dial(a)
    }

    private func click() {
        thump.impactOccurred()
        hud.dial(.click)
    }

    private func longClick() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        hud.dial(.longClick)
    }

    /// Several clicks in quick succession, as the HUD counts them (double = map/dash, 4 = brightness).
    private func clicks(_ n: Int) {
        thump.impactOccurred()
        for i in 0..<n {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.15) { hud.dial(.click) }
        }
    }
}
