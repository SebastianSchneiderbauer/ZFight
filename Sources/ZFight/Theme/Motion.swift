import AppKit
import SwiftUI

/// The three springs used across the whole app, read from the theme.
///
/// - `snap`: buttons, presses, toggles, small highlights (firm, no overshoot)
/// - `base`: panels, cards, menus, overlays, list moves
/// - `spatial`: camera moves, view transitions, large layout shifts (soft, slight overshoot)
///
/// With "reduce motion" on, every token becomes a short opacity-friendly ease instead.
enum MotionToken { case snap, base, spatial }

enum Motion {
    nonisolated(unsafe) static var file: ThemeFile.Motion = ThemeFile.load().motion
    @Observable fileprivate final class Preferences {
        var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private static let preferences = Preferences()
    static var reduce: Bool { preferences.reduced }

    static func spring(_ token: MotionToken) -> ThemeFile.Spring {
        switch token {
        case .snap: file.snap
        case .base: file.base
        case .spatial: file.spatial
        }
    }

    static func animation(_ token: MotionToken) -> Animation {
        let s = spring(token)
        if reduce { return .easeOut(duration: s.reducedFade) }
        return .spring(response: s.response, dampingFraction: s.damping)
    }

    static var snap: Animation { animation(.snap) }
    static var base: Animation { animation(.base) }
    static var spatial: Animation { animation(.spatial) }
    static var crossfade: Animation { reduce ? base : .easeInOut(duration: file.crossfade) }
    static var breathe: Animation { .easeInOut(duration: file.breathe / 2).repeatForever(autoreverses: true) }

    /// Presence: enters from where it belongs (slightly smaller, offset towards its origin)
    /// and leaves back the same way. Becomes a plain fade with reduced motion.
    static func presence(from edge: Edge? = nil, anchor: UnitPoint = .center, distance: CGFloat = 8) -> AnyTransition {
        if reduce { return .opacity }
        var t = AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: anchor))
        if let edge {
            let d = distance
            let offset: CGSize = switch edge {
            case .top: CGSize(width: 0, height: -d)
            case .bottom: CGSize(width: 0, height: d)
            case .leading: CGSize(width: -d, height: 0)
            case .trailing: CGSize(width: d, height: 0)
            }
            t = t.combined(with: .offset(offset))
        }
        return t
    }

    /// The outgoing section is invisible by the midpoint of the incoming spring.
    /// Both halves derive from the same progress so reversal needs no delayed work.
    static func section(distance: CGFloat) -> AnyTransition {
        if reduce { return .opacity }
        let visible = SectionPhase(progress: 1, distance: distance)
        return .asymmetric(
            insertion: .modifier(active: SectionPhase(progress: 0, distance: distance), identity: visible),
            removal: .modifier(active: SectionPhase(progress: 0, distance: 0),
                               identity: SectionPhase(progress: 1, distance: 0)))
    }

    /// Re-reads the system setting; called when accessibility options change.
    static func refresh() {
        preferences.reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

private struct SectionPhase: ViewModifier, Animatable {
    var progress: Double
    let distance: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity((2 * progress - 1).clamped(0, 1))
            .offset(y: distance * (1 - progress))
    }
}

/// `withAnimation` with one of the three tokens.
@MainActor
func animate<R>(_ token: MotionToken, _ body: () throws -> R) rethrows -> R {
    try withAnimation(Motion.animation(token), body)
}

// MARK: - Spring integrator

/// A small damped spring for values SwiftUI can't animate (the Metal canvas camera,
/// parallax tilt). Retargeting mid-flight keeps the current velocity, so every motion can be
/// interrupted and redirected without a jump.
struct SpringValue {
    var value: Double
    var target: Double
    var velocity: Double = 0
    var response: Double
    var damping: Double

    init(_ value: Double, token: MotionToken = .spatial) {
        self.value = value
        self.target = value
        let s = Motion.spring(token)
        response = s.response
        damping = s.damping
    }

    mutating func use(_ token: MotionToken) {
        let s = Motion.spring(token)
        response = s.response
        damping = s.damping
    }

    /// Jumps straight to a value (for 1:1 pointer following).
    mutating func set(_ v: Double) {
        value = v
        target = v
        velocity = 0
    }

    var isSettled: Bool {
        abs(value - target) < 0.0005 * max(1, abs(target)) && abs(velocity) < 0.001 * max(1, abs(target))
    }

    /// Advances by `dt` seconds using semi-implicit Euler in small sub-steps.
    mutating func step(_ dt: Double, reduced: Bool) {
        if reduced {
            // Reduced motion: an exponential ease that settles in about the token's fade time.
            let k = min(1, dt / 0.06)
            value += (target - value) * k
            velocity = 0
            if abs(value - target) < 0.0005 * max(1, abs(target)) { value = target }
            return
        }
        let omega = 2 * Double.pi / max(response, 0.01)
        let stiffness = omega * omega
        let damp = 2 * damping * omega
        var remaining = min(dt, 0.064)
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            let accel = -stiffness * (value - target) - damp * velocity
            velocity += accel * h
            value += velocity * h
            remaining -= h
        }
        if isSettled {
            value = target
            velocity = 0
        }
    }
}
