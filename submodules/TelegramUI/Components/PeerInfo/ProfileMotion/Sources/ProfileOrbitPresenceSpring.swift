import Foundation

/// A gift's spring-in (`ProfileOrbit`'s presence spring: stiffness `presenceStiffness`, damping `presenceDamping`,
/// mass 1) in closed form, from 0 at rest toward 1. The profile bakes it as render-server keyframes while its open runs,
/// then hands the live orbit its exact value and velocity (ProfileScreen/CLAUDE.md, "Gifts on open").
public enum ProfileOrbitPresenceSpring {
    private static var omega0: Double {
        return ProfileOrbit.presenceStiffness.squareRoot()
    }

    private static var decayRate: Double {
        return ProfileOrbit.presenceDamping * 0.5
    }

    private static var omegaD: Double {
        let a = self.decayRate
        return (self.omega0 * self.omega0 - a * a).squareRoot()
    }

    /// The value `t` seconds in: `1 − e^(−αt)·(cos ωd·t + α/ωd · sin ωd·t)`.
    public static func value(at t: Double) -> Double {
        let t = max(0.0, t)
        let a = self.decayRate
        let wd = self.omegaD
        return 1.0 - exp(-a * t) * (cos(wd * t) + a / wd * sin(wd * t))
    }

    /// The velocity `t` seconds in: `e^(−αt)·ω0²/ωd · sin ωd·t`.
    public static func velocity(at t: Double) -> Double {
        let t = max(0.0, t)
        let wd = self.omegaD
        return exp(-self.decayRate * t) * self.omega0 * self.omega0 / wd * sin(wd * t)
    }

    /// When the spring stays within `tolerance` of 1: its envelope `e^(−αt)·√(1 + (α/ωd)²)` falls under it.
    public static func settleTime(tolerance: Double) -> Double {
        let a = self.decayRate
        let amplitude = (1.0 + (a / self.omegaD) * (a / self.omegaD)).squareRoot()
        return max(0.0, log(amplitude / tolerance) / a)
    }

    /// The values from t = 0 at `rate` per second until the spring stays within 0.001 of 1, the last one 1.
    public static func samples(rate: Double) -> [Double] {
        let end = self.settleTime(tolerance: 0.001)
        let count = max(2, Int((end * rate).rounded(.up)) + 1)
        var values = (0 ..< count).map { self.value(at: Double($0) / rate) }
        values[count - 1] = 1.0
        return values
    }
}
