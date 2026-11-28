import Foundation

extension OpenQuikSession {
    public func setGradientColor1(_ color: LEDColor) {
        updateSettings { $0.grad1 = color }
        setMode(.gradient)
    }

    public func setGradientColor2(_ color: LEDColor) {
        updateSettings { $0.grad2 = color }
        setMode(.gradient)
    }

    public func setGradientColor3(_ color: LEDColor) {
        updateSettings { $0.grad3 = color }
        setMode(.gradient)
    }

    public func setGradientThirdColorEnabled(_ enabled: Bool) {
        updateSettings { $0.grad3on = enabled }
        setMode(.gradient)
    }

    public func setGradientFlowEnabled(_ enabled: Bool) {
        updateSettings { $0.gradAnim = enabled }
        setMode(.gradient)
    }

    public func selectEffect(_ effect: EffectID) {
        let changed = settings.effect != effect
        updateSettings { $0.effect = effect }
        if changed {
            resetRenderer(for: .effects)
        }
        setMode(.effects)
    }

    public func setEffectColor1(_ color: LEDColor) {
        updateSettings { $0.eff1 = color }
        setMode(.effects)
    }

    public func setEffectColor2(_ color: LEDColor) {
        updateSettings { $0.eff2 = color }
        setMode(.effects)
    }
}
