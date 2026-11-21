import Foundation
import OpenDXCore

enum ProductionEnvironmentFactory {
    static func makeEnvironment() -> PlatformEnvironment {
        PlatformEnvironment(
            controllerTransport: PlaceholderControllerTransportAdapter(),
            audioCapture: NativeAudioCaptureAdapter(),
            screenCapture: ScreenCaptureKitAdapter(),
            systemLifecycle: PlaceholderSystemLifecycleAdapter(),
            settingsStore: UserDefaultsSettingsStore(),
            clock: SystemClockAdapter()
        )
    }
}
