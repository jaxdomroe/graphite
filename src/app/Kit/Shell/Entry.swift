import AppKit

/// Runs the app. Called from the executable's C entry point, which keeps the
/// executable free of Swift sources of its own.
@_cdecl("graphite_main")
public func graphiteMain() -> Int32 {
    MainActor.assumeIsolated {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        // The application holds its delegate weakly.
        withExtendedLifetime(delegate) { application.run() }
    }
    return 0
}
