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
        MarkdownExport.shared.context = ctx
        if Demo.e2e {
            try? FileManager.default.removeItem(at: LectureFiles.root)
            NotesLink.urls = [Demo.arg("-server") ?? "http://127.0.0.1:8795"]
            NotesLink.token = Demo.arg("-token")
        }
        Look.apply()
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
        if let key = response.notification.request.content.userInfo["start"] as? String {
            await MainActor.run { AppRouter.shared.startKey = key }
        } else if let id = response.notification.request.content.userInfo["dump"] as? String {
            await MainActor.run { AppRouter.shared.dump = id }
        } else if response.actionIdentifier == "stop" {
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

/// The app's own type: New York for titles and the class's words, the system font for controls.
extension View {
    /// A filled ink button whose glyph flips with the theme, so it reads in light and dark.
    func inkProminent() -> some View {
        buttonStyle(.glassProminent).tint(Color(.label)).foregroundStyle(Color(.systemBackground))
    }

    /// The one ground every main screen sits on: the plain system background, no grey grouped fill.
    func page() -> some View {
        scrollContentBackground(.hidden).background(Color(.systemBackground))
    }
}

enum Look {
    static func serif(_ f: UIFont) -> UIFont {
        f.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: f.pointSize) } ?? f
    }

    static func apply() {
        let bar = UINavigationBar.appearance()
        let large = serif(.systemFont(ofSize: 31, weight: .bold))
        let inline = serif(.systemFont(ofSize: 17, weight: .semibold))
        bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
        bar.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
    }
}

/// Navigation requests from outside the views (notifications).
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()
    var open: String?
    /// A class reminder was tapped: open the + sheet with this subject (its `cardKey`).
    var startKey: String?
    /// Set from anywhere to show the live recording screen (Home presents it).
    var showLive = false
    /// A class to brain dump about (right after it ends, or from the reminder).
    var dump: String?
}

struct RootView: View {
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var router = AppRouter.shared
    @State private var service = TranscriptionService.shared

    var body: some View {
        Group {
            if onboarded && Demo.screen != "onboarding" {
                MainView()
            } else {
                OnboardingView { onboarded = true }
            }
        }
        // set on the window itself, so open sheets and covers (Settings) change at once too
        .onAppear { appearance.apply() }
        .onChange(of: appearance) { _, a in a.apply() }
        .alert("Slow Connection", isPresented: $service.askSlow) {
            Button("Transcribe on iPhone") { service.choose(.iPhone) }
            Button("Keep Trying Online", role: .cancel) { service.choose(.wait) }
        } message: {
            Text("Transcribing online is taking too long. This iPhone can do it instead, but it may be less accurate when a class mixes languages.")
        }
        .tint(Color(.label))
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
    /// Every window of the app follows this, including what's shown over it.
    @MainActor func apply() {
        let style: UIUserInterfaceStyle = switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            for w in (scene as? UIWindowScene)?.windows ?? [] { w.overrideUserInterfaceStyle = style }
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
