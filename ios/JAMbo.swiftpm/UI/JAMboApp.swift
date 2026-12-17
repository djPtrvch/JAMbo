import Core
import JAMboAudio
import Foundation
import SwiftUI
import UIKit

@main
struct JAMboApp: App {
    @State private var model: AppModel = {
        #if DEBUG
        let construction = LifecycleTrace.operation("model.construct")
        defer { construction.end() }
        #endif
        return AppModel()
    }()

    #if DEBUG
    private static let bundleDiagnostics: String = {
        let bundle = Bundle.main
        let modes = bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return "id=\(bundle.bundleIdentifier ?? "missing") background_modes=\(modes?.joined(separator: ",") ?? "missing")"
    }()
    #endif

    init() {
        #if DEBUG
        LifecycleTrace.mark("app.init")
        LifecycleTrace.mark("app.bundle \(Self.bundleDiagnostics) \(LifecycleTrace.memorySample)", critical: true)
        #endif
        trace("app init")
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ThemedRoot(model: model)
                .preferredColorScheme(model.appearance.scheme)
        }
        .onChange(of: phase) { _, newPhase in
            #if DEBUG
            switch newPhase {
            case .active:
                LifecycleTrace.mark("scene.active \(Self.bundleDiagnostics) background_audio_setting=\(model.settings.backgroundAudio) \(LifecycleTrace.memorySample)", critical: true)
            case .background:
                LifecycleTrace.mark("scene.background \(model.backgroundAudioDiagnostics) \(LifecycleTrace.memorySample) \(LifecycleTrace.unfinished)", critical: true)
            default:
                LifecycleTrace.mark("scene.\(newPhase) \(LifecycleTrace.unfinished)", critical: true)
            }
            #endif
            if newPhase == .active { model.activate() }
        }
    }
}

extension AppModel {
    func observeUIKitBackground() -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.handleUIKitBackground()
        }
    }

    private func handleUIKitBackground() {
        #if DEBUG
        let startedAt = LifecycleTrace.uptime
        let background = LifecycleTrace.operation("uikit.background.handler", log: false)
        LifecycleTrace.mark("uikit.background.handler.begin main=\(Thread.isMainThread) \(backgroundAudioDiagnostics) \(LifecycleTrace.memorySample) \(LifecycleTrace.unfinished)",
                            critical: true)
        defer {
            background.end()
            LifecycleTrace.mark("uikit.background.handler.end main=\(Thread.isMainThread) \(backgroundAudioDiagnostics) \(LifecycleTrace.unfinished)",
                                since: startedAt, critical: true)
        }
        #endif
        flushAutosave()
        enterBackground()
    }
}

/// Корень: подставляет тему по текущей схеме.
struct ThemedRoot: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = trace("root view")
        let _ = Theme.use(scheme)
        // Смена темы iPad — раскладка заново: ячейки .equatable() (ручки, шаги, дорожки, картинки FX) сравнивают
        // только свои данные и без этого оставались в цветах прежней темы (заливка ручек MIX).
        RootView(model: model)
            .id(scheme)
            // Playgrounds может показывать системную строку поверх окна.
            // Видимая строка резервирует верхнюю безопасную область для всей раскладки.
            .statusBarHidden(false)
    }
}


#if DEBUG
enum UIKitLifecycleTrace {
    static let observers = [
        (UIApplication.didFinishLaunchingNotification, "application.didFinishLaunching"),
        (UIApplication.willResignActiveNotification, "application.willResignActive"),
        (UIApplication.didEnterBackgroundNotification, "application.didEnterBackground"),
        (UIApplication.willEnterForegroundNotification, "application.willEnterForeground"),
        (UIApplication.didBecomeActiveNotification, "application.didBecomeActive"),
        (UIApplication.willTerminateNotification, "application.willTerminate"),
        (UIApplication.didReceiveMemoryWarningNotification, "application.memoryWarning"),
        (UIScene.willDeactivateNotification, "scene.willDeactivate"),
        (UIScene.didEnterBackgroundNotification, "scene.didEnterBackground"),
        (UIScene.willEnterForegroundNotification, "scene.willEnterForeground"),
        (UIScene.didActivateNotification, "scene.didActivate")
    ].map { name, event in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
            let memory = event == "application.memoryWarning" ? " \(LifecycleTrace.memorySample)" : ""
            let critical = event.hasSuffix("didEnterBackground") || event.hasSuffix("willResignActive")
                || event.hasSuffix("willTerminate") || event.hasSuffix("memoryWarning")
            LifecycleTrace.mark("uikit.\(event) main=\(Thread.isMainThread) \(LifecycleTrace.unfinished)\(memory)", critical: critical)
        }
    }
}
#endif
