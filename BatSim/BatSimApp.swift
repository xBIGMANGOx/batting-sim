import SwiftUI
import UIKit

@main
struct BatSimApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(AppModel.shared)
                .preferredColorScheme(.dark)
        }
    }
}

/// Sends an HDMI / AirPlay screen to its own scene showing the ballpark,
/// instead of mirroring the phone.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            let config = UISceneConfiguration(name: "External Display", sessionRole: connectingSceneSession.role)
            config.delegateClass = ExternalSceneDelegate.self
            return config
        }
        // The phone's own window: a plain configuration lets SwiftUI manage it.
        return UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    }
}

final class ExternalSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        let host = UIHostingController(rootView: TVRootView().environmentObject(AppModel.shared))
        host.view.backgroundColor = .black
        w.rootViewController = host
        w.isHidden = false
        window = w
        AppModel.shared.externalConnected = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        AppModel.shared.externalConnected = false
    }
}

// MARK: - Phone root

enum Screen: String, CaseIterable, Identifiable {
    case camera = "Hit", field = "Field", players = "Players", progress = "Progress", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .camera: return "camera.viewfinder"
        case .field: return "sportscourt"
        case .players: return "person.3"
        case .progress: return "chart.xyaxis.line"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel
    @State private var screen: Screen = .camera

    var body: some View {
        HStack(spacing: 0) {
            // Side rail (the phone is always sideways).
            VStack(spacing: 6) {
                ForEach(Screen.allCases) { s in
                    Button {
                        screen = s
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: s.icon).font(.system(size: 20, weight: .semibold))
                            Text(s.rawValue).font(.system(size: 10, weight: .semibold))
                        }
                        .frame(width: 62, height: 50)
                        .foregroundStyle(screen == s ? Color.black : Color.white)
                        .background(screen == s ? Color.yellow : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Spacer()
                if let p = app.currentPlayer {
                    Text(p.emoji).font(.system(size: 26))
                    Text(p.name).font(.system(size: 10)).lineLimit(1).frame(width: 62)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(Color.black)

            ZStack {
                switch screen {
                case .camera: CameraScreen(camera: app.camera)
                case .field: FieldScreen()
                case .players: PlayersView()
                case .progress: ProgressScreen()
                case .settings: SettingsView()
                }
                BannerOverlay()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            app.camera.start()
            app.startServices()
        }
        .onChange(of: app.startWizard) { _, start in
            if start { screen = .camera }
        }
        .fullScreenCover(isPresented: Binding(get: { !app.settings.hasOnboarded },
                                              set: { if !$0 { app.settings.hasOnboarded = true } })) {
            OnboardingView()
        }
    }
}

/// Big celebration text and new badges, over any screen.
struct BannerOverlay: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(spacing: 10) {
            if let b = app.banner {
                Text(b)
                    .font(.system(size: 34, weight: .black))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 24).padding(.vertical, 12)
                    .background(Color.yellow, in: Capsule())
                    .shadow(radius: 10)
                    .transition(.scale.combined(with: .opacity))
            }
            if !app.newBadges.isEmpty {
                HStack(spacing: 12) {
                    ForEach(app.newBadges) { b in
                        VStack(spacing: 2) {
                            Text(b.icon).font(.system(size: 40))
                            Text(b.title).font(.system(size: 14, weight: .bold))
                        }
                        .padding(10)
                        .background(Color.purple.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { app.newBadges = [] }
                }
            }
            Spacer()
        }
        .padding(.top, 60)
        .animation(.spring(), value: app.banner)
        .allowsHitTesting(false)
    }
}
