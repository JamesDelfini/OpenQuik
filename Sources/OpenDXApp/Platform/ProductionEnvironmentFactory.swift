import Foundation
import OpenDXCore

enum ProductionEnvironmentFactory {
    static func makeEnvironment() -> PlatformEnvironment {
        PlatformEnvironment(
            controllerTransport: PlaceholderControllerTransportAdapter(),
            audioCapture: PlaceholderAudioCaptureAdapter(),
            screenCapture: ScreenCaptureKitAdapter(),
            systemLifecycle: PlaceholderSystemLifecycleAdapter(),
            settingsStore: UserDefaultsSettingsStore(),
            clock: SystemClockAdapter()
        )
    }
}
