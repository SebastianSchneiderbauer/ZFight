import SwiftUI

// MARK: - Buttons

enum ButtonKind { case primary, secondary, quiet, destructive }

/// Every button in the app. Presses respond immediately (snap spring), hover lifts the fill.
struct ZButtonStyle: ButtonStyle {
    var kind: ButtonKind = .secondary
    var compact = false
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        ZButtonBody(configuration: configuration, kind: kind, compact: compact, fullWidth: fullWidth)
    }
}

private struct ZButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ButtonKind
    let compact: Bool
    let fullWidth: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hover = false

    var body: some View {
        configuration.label
            .font(theme.font(.label))
            .lineLimit(1)
            .padding(.horizontal, compact ? theme.spacing.s : theme.spacing.m)
            .frame(height: compact ? 24 : 30)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(fill))
            .contentShape(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(Motion.snap, value: configuration.isPressed)
            .animation(Motion.snap, value: hover)
            .onHover { hover = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: theme.colors.onAccent
        case .destructive: theme.colors.danger
        case .secondary: theme.colors.textPrimary
        case .quiet: hover ? theme.colors.textPrimary : theme.colors.textSecondary
        }
    }

    private var fill: Color {
        let c = theme.colors
        switch kind {
        case .primary:
            return configuration.isPressed ? c.accent.opacity(0.8) : hover ? c.accent.opacity(0.92) : c.accent
        case .secondary, .destructive:
            return configuration.isPressed ? c.controlFillPressed : hover ? c.controlFillHover : c.controlFill
        case .quiet:
            return configuration.isPressed ? c.controlFillPressed : hover ? c.controlFill : .clear
        }
    }
}

/// A square icon button for the top bar and cards.
struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    var action: () -> Void
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(active ? theme.colors.accent : hover ? theme.colors.textPrimary : theme.colors.textSecondary)
                .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                    .fill(active ? theme.colors.accent.opacity(0.14) : hover ? theme.colors.controlFillHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .animation(Motion.snap, value: active)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.snap, value: configuration.isPressed)
    }
}

// MARK: - Segmented control with a gliding highlight

struct SegmentedControl<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var pulse: Value? = nil
    var compact = false
    var dimmed: (Value) -> Bool = { _ in false }
    @Environment(\.theme) private var theme
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    animate(.base) { selection = item.value }
                } label: {
                    Text(item.title)
                        .font(theme.font(.label))
                        .foregroundStyle(selected ? theme.colors.textPrimary : dimmed(item.value) ? theme.colors.textTertiary : theme.colors.textSecondary)
                        .padding(.horizontal, compact ? 8 : 11)
                        .frame(height: compact ? 22 : 26)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: theme.radii.control - 1, style: .continuous)
                                    .fill(theme.colors.selection)
                                    .shadow(color: theme.colors.shadow.opacity(theme.isDark ? 0.4 : 0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "highlight", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                        .modifier(Hop(trigger: pulse == item.value))
                }
                .buttonStyle(PressScaleStyle())
                .animation(.easeOut(duration: 0.12), value: selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: theme.radii.control + 1, style: .continuous).fill(theme.colors.controlFill))
    }
}

// MARK: - Chip with an anchored menu

/// A quiet chip showing a default; clicking opens a small menu that grows out of the chip
/// and shrinks back into it.
struct ChipMenu<Value: Hashable>: View {
    let label: String?
    let options: [(value: Value, title: String, detail: String?)]
    @Binding var selection: Value
    var onSelect: ((Value) -> Void)? = nil
    @Environment(\.theme) private var theme
    @ViewState private var open = false
    @ViewState private var hover = false

    var body: some View {
        Button { animate(.base) { open.toggle() } } label: {
            HStack(spacing: 5) {
                if let label {
                    Text(label).foregroundStyle(theme.colors.textSecondary)
                }
                Text(options.first { $0.value == selection }?.title ?? "")
                    .foregroundStyle(theme.colors.textPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.colors.textTertiary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(theme.font(.label))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(open ? theme.colors.controlFillPressed : hover ? theme.colors.controlFillHover : theme.colors.controlFill))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(options, id: \.value) { option in
                    MenuRow(title: option.title, detail: option.detail, checked: option.value == selection) {
                        selection = option.value
                        onSelect?(option.value)
                        open = false
                    }
                }
            }
            .padding(5)
            .frame(minWidth: 200)
            .environment(\.theme, theme)
        }
        .accessibilityLabel(label ?? "")
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
    }
}

struct MenuRow: View {
    let title: String
    var detail: String? = nil
    var checked = false
    var destructive = false
    let action: () -> Void
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(checked ? 1 : 0)
                    .foregroundStyle(hover ? theme.colors.onAccent : theme.colors.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(theme.font(.body))
                    if let detail {
                        Text(detail).font(theme.font(.caption))
                            .foregroundStyle(hover ? theme.colors.onAccent.opacity(0.8) : theme.colors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(hover ? theme.colors.onAccent : destructive ? theme.colors.danger : theme.colors.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hover ? theme.colors.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Slider

/// A slim custom slider. Arrow keys step it, double-click resets it to its default.
struct ZSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.01
    var defaultValue: Double
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    var ends: (String, String)? = nil
    var enabled = true
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    @ViewState private var dragging = false
    @ViewState private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                Spacer()
                Text(format(value)).font(theme.font(.mono))
                    .foregroundStyle(value == defaultValue ? theme.colors.textTertiary : theme.colors.textPrimary)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                let w = geo.size.width
                let f = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                let zero = ((range.lowerBound < 0 ? 0 : range.lowerBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.colors.controlFillPressed).frame(height: 4)
                    Capsule().fill(enabled ? theme.colors.accent : theme.colors.textTertiary)
                        .frame(width: max(0, abs(f - zero) * w), height: 4)
                        .offset(x: min(f, zero) * w)
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .overlay(Circle().stroke(focused ? theme.colors.accent : .clear, lineWidth: 2))
                        .frame(width: 14, height: 14)
                        .scaleEffect(dragging ? 1.15 : hover ? 1.06 : 1)
                        .offset(x: f * (w - 14))
                        .animation(Motion.snap, value: dragging)
                }
                .frame(height: 16)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let t = ((g.location.x - 7) / max(1, w - 14)).clamped(0, 1)
                        set(range.lowerBound + t * (range.upperBound - range.lowerBound))
                    }
                    .onEnded { _ in dragging = false })
                .onTapGesture(count: 2) { animate(.snap) { value = defaultValue } }
            }
            .frame(height: 16)
            if let ends {
                HStack {
                    Text(ends.0)
                    Spacer()
                    Text(ends.1)
                }
                .font(theme.font(.caption))
                .foregroundStyle(theme.colors.textTertiary)
            }
        }
        .opacity(enabled ? 1 : 0.45)
        .allowsHitTesting(enabled)
        .onHover { hover = $0 }
        .focusable(enabled)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { set(value - step * 5); return .handled }
        .onKeyPress(.rightArrow) { set(value + step * 5); return .handled }
        .accessibilityRepresentation {
            Slider(value: $value, in: range) { Text(title) }
        }
    }

    private func set(_ v: Double) {
        value = (v / step).rounded() * step
        value = value.clamped(range.lowerBound, range.upperBound)
    }
}

/// Two-handle slider for the depth range (far … near).
struct RangeSlider: View {
    let title: String
    @Binding var low: Double
    @Binding var high: Double
    @Environment(\.theme) private var theme
    @ViewState private var active: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary)
                Spacer()
                Text("\(Int(low * 100)) – \(Int(high * 100))").font(theme.font(.mono))
                    .foregroundStyle(low == 0 && high == 1 ? theme.colors.textTertiary : theme.colors.textPrimary)
            }
            GeometryReader { geo in
                let w = geo.size.width - 14
                ZStack(alignment: .leading) {
                    LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6).clipShape(Capsule())
                        .overlay(Capsule().stroke(theme.colors.hairline))
                        .padding(.horizontal, 7)
                    Capsule().fill(theme.colors.accent.opacity(0.9))
                        .frame(width: max(0, (high - low) * w), height: 2)
                        .offset(x: 7 + low * w, y: 6)
                    knob(index: 0).offset(x: low * w)
                    knob(index: 1).offset(x: high * w)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let t = ((g.location.x - 7) / max(1, w)).clamped(0, 1)
                        if active == nil { active = abs(t - low) < abs(t - high) ? 0 : 1 }
                        if active == 0 { low = min(t, high - 0.02) } else { high = max(t, low + 0.02) }
                    }
                    .onEnded { _ in active = nil })
                .onTapGesture(count: 2) { animate(.snap) { low = 0; high = 1 } }
            }
            .frame(height: 18)
            HStack {
                Text("Far"); Spacer(); Text("Near")
            }
            .font(theme.font(.caption))
            .foregroundStyle(theme.colors.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(Int(low * 100)) to \(Int(high * 100)) percent")
        .accessibilityAdjustableAction { dir in
            if dir == .increment { high = min(1, high + 0.05) } else { low = max(0, low - 0.05) }
        }
    }

    private func knob(index: Int) -> some View {
        Circle().fill(Color.white)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .frame(width: 14, height: 14)
            .scaleEffect(active == index ? 1.15 : 1)
            .animation(Motion.snap, value: active)
    }
}

// MARK: - Switch

struct ZToggle: View {
    let title: String
    @Binding var isOn: Bool
    var detail: String? = nil
    var enabled = true
    @Environment(\.theme) private var theme

    var body: some View {
        Button { animate(.snap) { isOn.toggle() } } label: {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                    if let detail {
                        Text(detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Capsule()
                    .fill(isOn ? theme.colors.accent : theme.colors.controlFillPressed)
                    .frame(width: 30, height: 18)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(Color.white).padding(2)
                            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

// MARK: - Surfaces

extension View {
    /// A floating surface (cards, toasts, popovers): translucent fill, hairline, soft shadow.
    func surface(_ theme: Theme, radius: CGFloat? = nil, raised: Bool = true) -> some View {
        let r = radius ?? theme.radii.card
        let s = theme.shadows.card
        return background {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).fill(raised ? theme.colors.surfaceRaised : theme.colors.surface))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(theme.colors.hairline))
                .shadow(color: theme.colors.shadow.opacity(raised ? 1 : 0.5), radius: s.radius, y: s.y)
        }
    }
}

struct SectionTitle: View {
    let text: String
    @Environment(\.theme) private var theme
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(theme.font(.headline))
            .foregroundStyle(theme.colors.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KeyCap: View {
    let key: String
    @Environment(\.theme) private var theme
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(theme.font(.mono))
            .foregroundStyle(theme.colors.textTertiary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.colors.hairline))
    }
}

// MARK: - Feedback effects

/// A refused action: a small horizontal shake.
struct Shake: GeometryEffect {
    var amount: CGFloat = 5
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: amount * sin(animatableData * .pi * 4), y: 0))
    }
}

extension View {
    func shake(_ trigger: Int) -> some View {
        modifier(Shake(animatableData: CGFloat(trigger))).animation(Motion.reduce ? nil : .linear(duration: 0.3), value: trigger)
    }
}

/// Completion: one small hop, then rest.
struct Hop: ViewModifier {
    let trigger: Bool
    @ViewState private var lifted = false
    func body(content: Content) -> some View {
        content
            .offset(y: lifted ? -3 : 0)
            .onChange(of: trigger) { _, now in
                guard now, !Motion.reduce else { return }
                withAnimation(Motion.snap) { lifted = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    withAnimation(Motion.base) { lifted = false }
                }
            }
    }
}

/// "Needs attention": a slow breathe, never a blink.
struct Breathe: ViewModifier {
    let active: Bool
    @ViewState private var phase = false
    func body(content: Content) -> some View {
        content
            .opacity(active && phase ? 0.45 : 1)
            .onAppear { start() }
            .onChange(of: active) { _, _ in start() }
    }
    private func start() {
        guard active else { phase = false; return }
        withAnimation(.easeInOut(duration: Motion.file.breathe / 2).repeatForever(autoreverses: true)) { phase = true }
    }
}

// MARK: - Build compatibility

/// `@State` is a compiler macro in recent SDKs, and its plugin ships only with full Xcode.
/// `State` is still a property wrapper underneath, so this alias lets ZFight build with just the
/// command line tools (and on CI) with identical behaviour.
typealias ViewState = SwiftUI.State
