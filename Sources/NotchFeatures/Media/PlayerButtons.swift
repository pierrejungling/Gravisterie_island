// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// Strong ease-out: it moves at once, which is when the eye is on it.
private let pressCurve = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.11)
private let releaseSpring = Animation.spring(duration: 0.36, bounce: 0.35)

/// How the player's buttons feel: a wash under the pointer, a quick give while pressed, a small
/// spring back, and a ring that leaves the button on each click, so even a fast click is seen.
struct PlayerPressStyle: ButtonStyle {
    var diameter: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        Feel(configuration: configuration, diameter: diameter)
    }

    private struct Feel: View {
        let configuration: Configuration
        let diameter: CGFloat
        @State private var hovered = false
        @State private var clicks = 0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var enabled

        private struct Ring {
            var scale = 0.8
            var opacity = 0.0
        }

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .scaleEffect(pressed && !reduceMotion ? 0.9 : hovered && !reduceMotion ? 1.05 : 1)
                .background {
                    Circle()
                        .fill(.themeInk.opacity(pressed ? 0.16 : hovered ? 0.09 : 0))
                        .frame(width: diameter, height: diameter)
                }
                .background {
                    // A zero diameter keeps the give and the spring without wash or ring, for chips.
                    if !reduceMotion, diameter > 0 {
                        Circle()
                            .stroke(.themeAccent, lineWidth: 1.5)
                            .frame(width: diameter, height: diameter)
                            .keyframeAnimator(initialValue: Ring(), trigger: clicks) { ring, value in
                                ring.scaleEffect(value.scale).opacity(value.opacity)
                            } keyframes: { _ in
                                KeyframeTrack(\.scale) {
                                    MoveKeyframe(0.85)
                                    CubicKeyframe(1.35, duration: 0.32)
                                }
                                KeyframeTrack(\.opacity) {
                                    MoveKeyframe(0.7)
                                    CubicKeyframe(0, duration: 0.32)
                                }
                            }
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .animation(pressed ? pressCurve : releaseSpring, value: pressed)
                .animation(.easeOut(duration: 0.14), value: hovered)
                .onHover { hovered = $0 && enabled }
                .onChange(of: pressed) { was, now in
                    if was, !now { clicks += 1 }
                }
        }
    }
}

/// A symbol that turns into another when it changes, as play does into pause.
struct MorphingSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .contentTransition(.symbolEffect(.replace.downUp.byLayer))
            .animation(.snappy(duration: 0.25), value: name)
    }
}

/// A skip arrow that leans the way it skips, then settles.
struct SkipSymbol: View {
    let name: String
    /// -1 back, 1 ahead.
    let direction: CGFloat
    let taps: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .symbolEffect(.bounce, value: reduceMotion ? 0 : taps)
            .keyframeAnimator(initialValue: CGFloat(0), trigger: taps) { symbol, x in
                symbol.offset(x: reduceMotion ? 0 : x)
            } keyframes: { _ in
                CubicKeyframe(6 * direction, duration: 0.1)
                SpringKeyframe(0, duration: 0.3, spring: .init(duration: 0.3, bounce: 0.4))
            }
    }
}

/// A volume track: click or drag along it. Its knob grows under the pointer.
struct VolumeTrack: View {
    let level: Double
    let name: String
    var width: CGFloat = 82
    /// The level at the end of the track: 2 for an app that can be amplified.
    var top = 1.0
    let set: (Double) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        let value = min(max(level / top, 0), 1)
        let active = hovered || dragging
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.themeInk.opacity(0.18)).frame(height: active ? 6 : 4)
                Capsule().fill(level > 1 ? Color(red: 1.0, green: 0.72, blue: 0.25) : theme.color(.accent))
                    .frame(width: max(0, proxy.size.width * value), height: active ? 6 : 4)
                if top > 1 {
                    // Where the app's own volume is.
                    Capsule().fill(.themeInk.opacity(0.5)).frame(width: 1.5, height: 9)
                        .offset(x: proxy.size.width / top - 0.75)
                }
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: 11, height: 11)
                    .scaleEffect(dragging ? 1.25 : active ? 1 : 0.6)
                    .opacity(active ? 1 : 0)
                    .offset(x: min(max(proxy.size.width * value - 5.5, 0), proxy.size.width - 11))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        let level = min(max(drag.location.x / max(proxy.size.width, 1), 0), 1) * top
                        // Near 100% it settles there.
                        set(top > 1 && abs(level - 1) < 0.04 ? 1 : level)
                    }
                    .onEnded { _ in dragging = false })
        }
        .frame(width: width, height: 22)
        // The bar glides to a new level (mute, a click) but follows a drag at once.
        .animation(dragging || reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.15), value: value)
        .animation(.easeOut(duration: 0.14), value: active)
        .onHover { hovered = $0 }
        .help("Volume de \(name) : \(Int((level * 100).rounded())) %")
        .accessibilityElement()
        .accessibilityLabel("Volume de \(name)")
        .accessibilityValue("\(Int((level * 100).rounded())) %")
        .accessibilityAdjustableAction { set(min(max(level + ($0 == .increment ? 0.1 : -0.1), 0), top)) }
    }
}

/// The big player's own mute and volume, centred under the transport: the button on one side, the
/// figure on the other, the same width. It's the Sound tab's volume for that app.
struct PlayerVolume: View {
    let sound: AppSoundControl
    let app: String

    var body: some View {
        let muted = sound.isMuted(app)
        let level = muted ? 0 : sound.level(app)
        HStack(spacing: 10) {
            Button {
                sound.toggleMute(app)
            } label: {
                MorphingSymbol(name: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(muted ? ThemeStyle.themeAccent : .themeInk)
                    .frame(width: 36, height: 28)
            }
            .buttonStyle(PlayerPressStyle(diameter: 28))
            .help(muted ? "Remettre le son" : "Couper le son")
            .accessibilityLabel(muted ? "Remettre le son" : "Couper le son")
            VolumeTrack(level: level, name: "la lecture affichée", width: 170, top: 2) { new in
                if muted, new > 0 { sound.toggleMute(app) }
                sound.setLevel(new, app)
            }
            Text("\(Int((level * 100).rounded())) %")
                .themeFont(.mono, size: 10.5)
                .monospacedDigit()
                .contentTransition(.numericText(value: level))
                .animation(.snappy(duration: 0.2), value: level)
                .foregroundStyle(.themeSecondary)
                .frame(width: 36)
        }
        .frame(maxWidth: .infinity)
    }
}
