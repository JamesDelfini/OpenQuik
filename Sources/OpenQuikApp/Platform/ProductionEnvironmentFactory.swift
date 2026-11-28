import Foundation
import OpenQuikCore

enum ProductionEnvironmentFactory {
    static func makeEnvironment() -> PlatformEnvironment {
        PlatformEnvironment(
            controllerTransport: NativeUSBControllerTransportAdapter(),
            audioCapture: NativeAudioCaptureAdapter(),
            screenCapture: ScreenCaptureKitAdapter(),
            systemLifecycle: NativeSystemLifecycleAdapter(),
            settingsStore: UserDefaultsSettingsStore(),
            clock: SystemClockAdapter()
        )
    }
}
