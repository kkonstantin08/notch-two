//
//  MarqueeTextView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 08/08/2024.
//

import SwiftUI

struct MusicSneakPeekCaption: View {
    let title: String
    let color: Color
    let persistent: Bool
    let alignment: Alignment

    var body: some View {
        Group {
            if persistent {
                label
            } else {
                ViewThatFits(in: .horizontal) {
                    label.fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 8) {
                        Image(systemName: "music.note").foregroundStyle(.gray)
                        GeometryReader { geometry in
                            MarqueeText(title, color: color, delayDuration: 1, frameWidth: geometry.size.width)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .frame(height: 16)
    }

    private var label: some View {
        HStack(spacing: 8) {
            Image(systemName: "music.note").foregroundStyle(.gray)
            Text(title).foregroundStyle(color).lineLimit(1)
        }
    }
}

struct SizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

struct MeasureSizeModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.background(GeometryReader { geometry in
            Color.clear.preference(key: SizePreferenceKey.self, value: geometry.size)
        })
    }
}

struct MarqueeText: View {
    let text: String
    let font: Font
    let nsFont: NSFont.TextStyle
    let color: Color
    let delayDuration: Double
    let frameWidth: CGFloat

    @State private var textWidth: CGFloat = 0

    init(_ text: String, font: Font = .body, nsFont: NSFont.TextStyle = .body, color: Color = .primary, delayDuration: Double = 3.0, frameWidth: CGFloat) {
        self.text = text
        self.font = font
        self.nsFont = nsFont
        self.color = color
        self.delayDuration = delayDuration
        self.frameWidth = frameWidth
    }

    var body: some View {
        let scroll = frameWidth > 0 && textWidth > frameWidth
        Text(text)
            .font(font)
            .foregroundColor(color)
            .fixedSize()
            .modifier(MeasureSizeModifier())
            .onPreferenceChange(SizePreferenceKey.self) { textWidth = $0.width }
            .opacity(scroll ? 0 : 1)
            .frame(width: frameWidth, height: NSFont.preferredFont(forTextStyle: nsFont).pointSize * 1.3,
                   alignment: .leading)
            .overlay {
                if scroll {
                    MarqueeStrip(text: text, font: font, color: color, width: textWidth, delay: delayDuration)
                        .frame(width: 2 * textWidth + MarqueeStrip.gap)
                        .frame(width: frameWidth, alignment: .leading)
                        .id(text)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

// Core Animation moves the two copies without laying out SwiftUI on each frame.
private struct MarqueeStrip: NSViewRepresentable {
    let text: String
    let font: Font
    let color: Color
    let width: CGFloat
    let delay: TimeInterval
    static let gap: CGFloat = 20

    struct Copies: View {
        let strip: MarqueeStrip

        var body: some View {
            HStack(spacing: MarqueeStrip.gap) {
                Text(strip.text)
                Text(strip.text)
            }
            .font(strip.font)
            .foregroundColor(strip.color)
            .fixedSize()
        }
    }

    func makeNSView(context: Context) -> NSHostingView<Copies> {
        let view = NSHostingView(rootView: Copies(strip: self))
        view.sizingOptions = []
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSHostingView<Copies>, context: Context) {
        let old = view.rootView.strip
        if old.color != color || old.font != font || old.width != width || old.delay != delay {
            view.rootView = Copies(strip: self)
        }
        guard let layer = view.layer else { return }
        if old.width == width, old.delay == delay, layer.animation(forKey: "scroll") != nil { return }
        let travel = width + Self.gap
        let duration = (width + Self.gap / 2) / 30
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, 0, -travel]
        animation.keyTimes = [0, NSNumber(value: delay / (delay + duration)), 1]
        animation.duration = delay + duration
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "scroll")
    }

    static func dismantleNSView(_ view: NSHostingView<Copies>, coordinator: ()) {
        view.layer?.removeAnimation(forKey: "scroll")
    }
}

struct TimedLyricText: View {
    let text: String
    let font: Font
    let nsFont: NSFont.TextStyle
    let color: Color
    let displayDuration: Double?
    let animationID: Double?
    let startDelay: Double
    let endLead: Double
    let frameWidth: CGFloat

    private enum TimingProfile {
        static let shortLineScrollDuration: Double = 0.35
        static let minStartDelay: Double = 0.35
        static let minScrollDuration: Double = 0.55
        static let pxPerSecond: CGFloat = 52
        static let maxBookendShare: Double = 0.42
        static let startDelayShare: Double = 0.28
    }

    @State private var textSize: CGSize = .zero
    @State private var offset: CGFloat = 0
    @State private var animationToken = UUID()

    init(
        _ text: String,
        font: Font = .body,
        nsFont: NSFont.TextStyle = .body,
        color: Color = .primary,
        displayDuration: Double? = nil,
        animationID: Double? = nil,
        startDelay: Double = 0.4,
        endLead: Double = 0.9,
        frameWidth: CGFloat
    ) {
        self.text = text
        self.font = font
        self.nsFont = nsFont
        self.color = color
        self.displayDuration = displayDuration
        self.animationID = animationID
        self.startDelay = startDelay
        self.endLead = endLead
        self.frameWidth = frameWidth
    }

    private var finalOffset: CGFloat {
        min(frameWidth - textSize.width, 0)
    }

    private var needsScrolling: Bool {
        finalOffset < 0
    }

    private var naturalScrollDuration: Double {
        max(Double(abs(finalOffset) / TimingProfile.pxPerSecond), TimingProfile.minScrollDuration)
    }

    private var animationTiming: (delay: Double, duration: Double) {
        guard let displayDuration, displayDuration > 0 else {
            return (startDelay, naturalScrollDuration)
        }

        let minimumScrollDuration = min(TimingProfile.shortLineScrollDuration, displayDuration)
        guard displayDuration > minimumScrollDuration else {
            return (0, minimumScrollDuration)
        }

        let bookendBudget = min(startDelay + endLead, displayDuration * TimingProfile.maxBookendShare)
        let delay = resolvedStartDelay(from: bookendBudget)
        let scrollDuration = max(displayDuration - bookendBudget, 0)

        return (delay, scrollDuration)
    }

    private func resolvedStartDelay(from bookendBudget: Double) -> Double {
        let dynamicDelay = bookendBudget * TimingProfile.startDelayShare
        let preferredDelay = max(TimingProfile.minStartDelay, dynamicDelay)

        return min(startDelay, preferredDelay, bookendBudget)
    }

    var body: some View {
        GeometryReader { _ in
            Text(text)
                .id(text)
                .font(font)
                .foregroundColor(color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .offset(x: offset)
                .modifier(MeasureSizeModifier())
                .onPreferenceChange(SizePreferenceKey.self) { size in
                    textSize = CGSize(width: size.width, height: NSFont.preferredFont(forTextStyle: nsFont).pointSize)
                    restartAnimationIfNeeded()
                }
                .onChange(of: text) { _ in restartAnimationIfNeeded() }
                .onChange(of: frameWidth) { _ in restartAnimationIfNeeded() }
                .onChange(of: animationID) { _ in restartAnimationIfNeeded() }
        }
        .frame(width: frameWidth, alignment: .leading)
        .clipped()
        .frame(height: textSize.height * 1.3)
    }

    private func restartAnimationIfNeeded() {
        animationToken = UUID()
        let token = animationToken

        var resetTransaction = Transaction()
        resetTransaction.animation = nil
        withTransaction(resetTransaction) {
            offset = 0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            guard animationToken == token, needsScrolling else { return }
            let timing = animationTiming
            withAnimation(.linear(duration: timing.duration).delay(timing.delay)) {
                offset = finalOffset
            }
        }
    }
}
