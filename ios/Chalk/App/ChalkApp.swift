import SwiftData
import SwiftUI
import UserNotifications

@main
struct ChalkApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    let container: ModelContainer

    init() {
        let demo = Demo.isOn
        let config = ModelConfiguration(isStoredInMemoryOnly: demo)
        container = try! ModelContainer(for: SchoolYear.self, Subject.self, Term.self, Lecture.self,
                                        configurations: config)
        let ctx = container.mainContext
        TranscriptionService.shared.context = ctx
        RecordingSession.shared.context = ctx
        if demo {
            TranscriptionService.shared.disabled = true
            Demo.seed(ctx)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onAppear {
                    if !Demo.isOn { TranscriptionService.shared.resume() }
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
}

struct RootView: View {
    @AppStorage("onboarded") private var onboarded = false
    @State private var router = AppRouter.shared

    var body: some View {
        Group {
            if onboarded && Demo.screen != "onboarding" {
                HomeView()
            } else {
                OnboardingView { onboarded = true }
            }
        }
    }
}
