import SwiftData
import SwiftUI
import UserNotifications

@main
struct ChalkApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.scenePhase) private var phase
    let container: ModelContainer

    init() {
        let demo = Demo.isOn || Demo.e2e
        let config = ModelConfiguration(isStoredInMemoryOnly: demo)
        container = try! ModelContainer(for: SchoolYear.self, Subject.self, Term.self, Lecture.self,
                                        configurations: config)
        let ctx = container.mainContext
        TranscriptionService.shared.context = ctx
        RecordingSession.shared.context = ctx
        NotesSync.shared.context = ctx
        if Demo.e2e {
            try? FileManager.default.removeItem(at: LectureFiles.root)
            NotesLink.urls = [Demo.arg("-server") ?? "http://127.0.0.1:8795"]
            NotesLink.token = Demo.arg("-token")
        }
        if demo {
            TranscriptionService.shared.disabled = true
            Demo.seed(ctx)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onAppear {
                    if Demo.e2e {
                        NotesSync.shared.kickAll()
                    } else if !Demo.isOn {
                        Recovery.endStaleActivities()
                        TranscriptionService.shared.resume()
                    }
                }
                .onChange(of: phase) {
                    if phase == .active && !Demo.isOn {
                        NotesSync.shared.kickAll()
                        Task { await GroqEngine.refreshKey(); TranscriptionService.shared.kick() }
                        NotesSync.shared.startPolling()
                    }
                }
        }
        .modelContainer(container)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Notify.setUp(delegate: self)
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.actionIdentifier == "stop" {
            await MainActor.run { RecordingSession.shared.end() }
        } else if let id = response.notification.request.content.userInfo["lecture"] as? String {
            await MainActor.run { AppRouter.shared.open = id }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Navigation requests from outside the views (notifications).
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()
    var open: String?
    /// Set from anywhere to show the live recording screen (Home presents it).
    var showLive = false
}

struct RootView: View {
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var router = AppRouter.shared

    var body: some View {
        Group {
            if onboarded && Demo.screen != "onboarding" {
                HomeView()
            } else {
                OnboardingView { onboarded = true }
            }
        }
        .preferredColorScheme(appearance.scheme)
    }
}

/// Light, Dark, or follow the iPhone (Settings > Appearance).
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
