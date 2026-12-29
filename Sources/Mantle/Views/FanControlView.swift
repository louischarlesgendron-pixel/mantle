import SwiftUI
import MantleCore

/// Fan control used by both the Fans page in the panel and Settings > Fans: moods (pick
/// what you're doing), Automatic, Full blast and Manual, how long the choice lasts, and a
/// line saying who has the fans right now.
struct FanProfilePicker: View {
    @Environment(\.liquidLook) private var liquid
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let current = model.settings.fanMode.profile
        let choices = FanMode.Profile.picker + (current == .custom ? [.custom] : [])
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 4) {
                ForEach(choices) { profile in
                    row(profile, selected: profile == current)
                }
            }
            Live {
                Label(model.fanReason.summary, systemImage: reasonSymbol(model.fanReason))
                    .font(theme.font(0.8)).foregroundStyle(reasonTint(model.fanReason))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let tuning = FanGovernor.tuning(for: model.settings.fanMode) {
                Live { FanCurvePreview(curve: tuning.curve, celsius: model.hottestCPU) }
                    .frame(height: 86)
            }
            if current != .automatic {
                HStack {
                    Text("Keep it").font(theme.font(0.82)).foregroundStyle(QuietText())
                    Spacer()
                    Menu {
                        ForEach(FanModeDuration.allCases) { d in
                            Button { model.setFanDuration(d) } label: {
                                if d == model.settings.fanModeDuration { Label(d.title, systemImage: "checkmark") }
                                else { Text(d.title) }
                            }
                        }
                    } label: {
                        Text(durationLabel).font(theme.font(0.82, weight: .semibold))
                    }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                }
            }
            FanHelperNotice()
        }
    }

    private var durationLabel: String {
        if let until = model.settings.fanModeUntil {
            return "until \(until.formatted(date: .omitted, time: .shortened))"
        }
        return model.settings.fanModeDuration.title
    }

    private func row(_ profile: FanMode.Profile, selected: Bool) -> some View {
        Button { model.setFanProfile(profile) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: profile.symbol).font(.system(size: 14, weight: .medium))
                    .frame(width: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.title).font(theme.font(0.9, weight: .semibold)).lineLimit(1)
                    if selected {
                        Text(profile.detail).font(theme.font(0.76))
                            .foregroundStyle(liquid ? Color.black.opacity(0.65) : Color.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).padding(.top, 2) }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .foregroundStyle(selected ? (liquid ? Color.black.opacity(0.85) : .white) : Color.primary)
            .background(RoundedRectangle(cornerRadius: liquid ? 14 : 10, style: .continuous)
                .fill(selected ? (liquid ? Color.white.opacity(0.94) : theme.accentColor) : Color.primary.opacity(liquid ? 0.12 : 0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(profile.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func reasonSymbol(_ r: FanGovernor.Reason) -> String {
        switch r {
        case .safetyBoost: return "exclamationmark.triangle.fill"
        case .batteryPause: return "battery.75"
        case .following, .steady: return "fan"
        case .noTemperature: return "thermometer.medium"
        default: return "apple.logo"
        }
    }

    private func reasonTint(_ r: FanGovernor.Reason) -> Color {
        if case .safetyBoost = r { return .orange }
        return .secondary
    }
}

/// Says why fan changes might not take effect.
struct FanHelperNotice: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    private var noticeMessage: (text: String, symbol: String, tint: Color)? {
        switch model.fanHelperStatus {
        case .notInstalled:
            return ("Changing fan speed needs the fan helper. Install it in Settings > Fans.", "lock", .secondary)
        case .installedButRefusing:
            return ("The fan helper needs your OK again for this copy of Mantle.", "lock.trianglebadge.exclamationmark", .orange)
        case .running:
            if model.fanHelperOutdated {
                return ("The fan helper is out of date. Update it in Settings > Fans.", "arrow.triangle.2.circlepath", .orange)
            }
            // Older helpers hand the fans to macOS at 98 °C instead of holding full speed.
            if model.fanHelperBehind {
                return ("Update the fan helper so it holds full speed when the chip is very hot.", "arrow.triangle.2.circlepath", .orange)
            }
            return nil
        }
    }

    var body: some View {
        if let message = noticeMessage {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(message.text, systemImage: message.symbol)
                    .font(theme.font(0.82)).foregroundStyle(message.tint)
                Spacer(minLength: 4)
                Button("Open Settings") {
                    SettingsTab.shared.selected = "fans"
                    SettingsWindowController.shared.show()
                }
                .controlSize(.small)
            }
        }
        if let err = model.fanError {
            Text(err).font(theme.font(0.82)).foregroundStyle(.red)
        }
    }
}

/// The RPM / % switch for how speeds are shown and set.
struct FanUnitToggle: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        PillSegments(options: FanUnit.allCases.map { ($0, $0.title) },
                       selection: $model.settings.fanUnit, compact: true)
            .accessibilityLabel("Show speeds in")
            .fixedSize()
    }
}

/// A switch between a few choices: the chosen one sits on a solid white pill (like Control
/// Center's on-state), the others are plain text on a grey track.
///
/// Not the system segmented control: in the panel (a window that is never key) it greys out
/// the chosen side and leaves the other one bright, so with Manual chosen, Automatic looked
/// selected.
struct PillSegments<Value: Hashable>: View {
    @Environment(\.theme) private var theme
    let options: [(Value, String)]
    @Binding var selection: Value
    /// Fits its labels (for small switches) instead of filling the width.
    var compact = false
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let value = options[i].0
                let on = value == selection
                Button {
                    guard !on else { return }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { selection = value }
                } label: {
                    Text(options[i].1)
                        .font(theme.font(compact ? 0.78 : 0.88, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: compact ? nil : .infinity)
                        .padding(.horizontal, compact ? 10 : 8)
                        .padding(.vertical, compact ? 3 : 5)
                        .foregroundStyle(on ? Color.black : Color.primary.opacity(0.7))
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white)
                                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.12)))
    }
}

/// One fan: live speed, its range, and (in Manual) automatic or a set speed.
struct FanRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @Environment(\.theme) private var theme
    let fan: FanInfo
    /// While the slider is held: the value under the thumb, committed on release.
    @State private var draft: Double?

    private var unit: FanUnit { model.settings.fanUnit }
    private var isManualMode: Bool { model.settings.fanMode.profile == .manual }
    private var target: FanTarget {
        model.settings.fanMode.manualTargets(for: model.fans)[fan.index] ?? .automatic
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.fans.count > 1 ? "Fan \(fan.index + 1)" : "Fan").font(theme.font(0.95, weight: .semibold))
                if fan.isManual {
                    Text("Forced").font(theme.font(0.72, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(theme.accentColor.opacity(0.22), in: Capsule())
                }
                Spacer()
                Text(speedText(rpm: fan.currentRPM)).font(theme.font(1.0, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            UsageBar(fraction: fan.fraction)
            HStack {
                Text("\(Int(fan.minRPM))–\(Int(fan.maxRPM)) rpm")
                Spacer()
                if let t = fan.targetRPM, fan.isManual { Text("target \(speedText(rpm: t))") }
            }
            .font(theme.font(0.75)).foregroundStyle(QuietText()).monospacedDigit()

            if isManualMode { manualControls }
        }
    }

    @ViewBuilder private var manualControls: some View {
        PillSegments(options: [(false, "Automatic"), (true, "Manual")], selection: Binding(
            get: { target != .automatic },
            set: { $0 ? set(startTarget) : set(.automatic) }
        ))
        .accessibilityLabel("Fan \(fan.index + 1) control")
        .padding(.top, 2)

        if target != .automatic {
            HStack(spacing: 8) {
                stepButton("minus", -1)
                Slider(value: Binding(get: { draft ?? sliderValue }, set: { draft = $0 })
                        .snapped(to: unit == .rpm ? 50 : 1, in: sliderRange),
                       in: sliderRange) { editing in
                    if !editing, let d = draft { commit(d); draft = nil }
                }
                // In Settings' grouped Form an unlabeled slider still gets a label column,
                // which left a wide gap after the minus button.
                .labelsHidden()
                stepButton("plus", 1)
                Text(unit == .rpm ? "\(Int(draft ?? sliderValue))" : "\(Int(draft ?? sliderValue))%")
                    .font(theme.font(0.85, weight: .medium)).monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }

    private func stepButton(_ symbol: String, _ direction: Double) -> some View {
        Button {
            let step = unit == .rpm ? 250.0 : 5.0
            commit(min(max(sliderValue + direction * step, sliderRange.lowerBound), sliderRange.upperBound))
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction < 0 ? "Slower" : "Faster")
    }

    private var sliderRange: ClosedRange<Double> {
        unit == .rpm ? fan.minRPM...max(fan.maxRPM, fan.minRPM + 1) : 0...100
    }

    private var sliderValue: Double {
        switch unit {
        case .rpm: return target.rpm(for: fan) ?? fan.clampedRPM(fan.currentRPM)
        case .percent: return (target.percent(for: fan) ?? fan.fraction * 100).rounded()
        }
    }

    /// Switching a fan to manual starts from the speed it's turning at now.
    private var startTarget: FanTarget {
        unit == .rpm ? .rpm(fan.clampedRPM(fan.currentRPM).rounded()) : .percent((fan.fraction * 100).rounded())
    }

    private func commit(_ value: Double) {
        set(unit == .rpm ? .rpm(value.rounded()) : .percent(value.rounded()))
    }

    private func set(_ t: FanTarget) {
        var all = model.settings.fanMode.manualTargets(for: model.fans)
        all[fan.index] = t
        model.settings.lastManualFans = all
        model.settings.fanMode = .manual(all)
    }

    private func speedText(rpm: Double) -> String {
        switch unit {
        case .rpm: return "\(Int(rpm)) rpm"
        case .percent:
            guard fan.maxRPM > fan.minRPM else { return "–" }
            let p = (fan.clampedRPM(rpm) - fan.minRPM) / (fan.maxRPM - fan.minRPM) * 100
            // A stopped fan sits below its minimum: say 0%, not the minimum's 0%-plus.
            return rpm < fan.minRPM ? "0%" : "\(Int(p.rounded()))%"
        }
    }
}

/// A small chart of a curve: fan % against temperature, with where the chip is now.
struct FanCurvePreview: View {
    @Environment(\.theme) private var theme
    let curve: FanCurve
    let celsius: Double?
    private let range: ClosedRange<Double> = 30...100

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height - 14
            let x = { (c: Double) in CGFloat((c - range.lowerBound) / (range.upperBound - range.lowerBound)) * w }
            let y = { (p: Double) in h - CGFloat(p / 100) * h }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)).frame(height: h)
                Path { p in
                    let temps = stride(from: range.lowerBound, through: range.upperBound, by: 1)
                    for (i, c) in temps.enumerated() {
                        let pt = CGPoint(x: x(c), y: y(curve.percent(at: c)))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(theme.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let c = celsius, c.isFinite {
                    let cx = x(min(max(c, range.lowerBound), range.upperBound))
                    Path { p in p.move(to: CGPoint(x: cx, y: 0)); p.addLine(to: CGPoint(x: cx, y: h)) }
                        .stroke(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Circle().fill(theme.accentColor).frame(width: 8, height: 8)
                        .position(x: cx, y: y(curve.percent(at: c)))
                }
                HStack {
                    Text("\(Int(range.lowerBound))°")
                    Spacer()
                    if let c = celsius { Text("now \(Format.celsius(c)) → \(Int(curve.percent(at: c).rounded()))%") }
                    Spacer()
                    Text("\(Int(range.upperBound))°")
                }
                .font(theme.font(0.7)).foregroundStyle(QuietText()).monospacedDigit()
                .offset(y: h + 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fan curve")
    }
}

extension AppModel {
    /// Switches to a mood or another fan choice, and starts its timer if one is set.
    func setFanProfile(_ profile: FanMode.Profile) {
        var s = settings
        switch profile {
        case .automatic: s.fanMode = .automatic
        case .everyday, .videos, .aiWork, .heavyLoad:
            if let mood = profile.mood { s.fanMode = .mood(mood) }
        case .max: s.fanMode = .fullSpeed
        case .custom: return
        case .manual:
            guard s.fanMode.profile != .manual else { return }
            // Bring back the last manual settings. With none, every fan starts on automatic,
            // so picking Manual alone never changes a fan's speed.
            s.fanMode = .manual(s.lastManualFans)
        }
        s.fanModeUntil = s.fanMode == .automatic ? nil : s.fanModeDuration.endDate(from: Date())
        settings = s
    }

    /// How long the current choice lasts; restarts the clock from now.
    func setFanDuration(_ d: FanModeDuration) {
        var s = settings
        s.fanModeDuration = d
        s.fanModeUntil = s.fanMode == .automatic ? nil : d.endDate(from: Date())
        settings = s
    }
}

/// Home widget: every fan mood as a round icon button, like Control Center's switches.
/// The chosen one sits on a solid white circle. Tap the title to open the Fans page.
struct FanMoodsRow: View {
    @Environment(\.liquidLook) private var liquid
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    var open: () -> Void

    /// Manual needs the Fans page, so the row offers the one-tap choices.
    static let choices: [FanMode.Profile] = [.automatic, .everyday, .videos, .aiWork, .heavyLoad, .max]

    var body: some View {
        let current = model.settings.fanMode.profile
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Text("Fan Mood").font(theme.font(0.92, weight: .semibold))
                    Text(current.title).font(theme.font(0.78)).foregroundStyle(QuietText()).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Self.margin)
            if liquid { scrollingMoods(current) } else {
                HStack(spacing: 0) {
                    ForEach(Self.choices) { p in
                        FanMoodButton(profile: p, isOn: p == current) { model.setFanProfile(p) }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Self.margin)
            }
        }
        .padding(.vertical, 12)
        .glassTile(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .help(model.fanHelperVersion == nil ? "Changing fan speed needs the fan helper (Settings > Fans)" : "Fan mood")
    }
}

private extension FanMoodsRow {
    static let margin: CGFloat = 14

    /// Liquid Glass is narrower, so the moods keep their distance and scroll sideways. A mood is
    /// always cut by the edge, which shows there is more.
    func scrollingMoods(_ current: FanMode.Profile) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(Self.choices) { p in
                        FanMoodButton(profile: p, isOn: p == current) {
                            model.setFanProfile(p)
                            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(p, anchor: .center) }
                        }
                        .fixedSize()
                        .id(p)
                    }
                }
                .padding(.horizontal, Self.margin)
            }
            .scrollIndicators(.never)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.margin)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.margin * 2)
                }
            }
            // A moment later on purpose: scrolling while the panel is being put on screen cancels
            // its fade in, and it stays invisible.
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(current, anchor: .center) } }
            .onChange(of: current) { _, now in withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(now, anchor: .center) } }
        }
    }
}

/// One mood as a round button with its own icon and a short name under it.
struct FanMoodButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.panelStyle) private var style
    let profile: FanMode.Profile
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                FanMoodIcon(profile: profile, tint: isOn ? (style == .island ? .white : theme.accentOnWhite) : .primary,
                            badgeFill: isOn ? (style == .island ? theme.accentColor : .white) : nil)
                    .frame(width: 44, height: 44)
                    .background { if isOn { Circle().fill(style == .island ? theme.accentColor : .white) } }
                    .tileSurface(Circle())
                    .contentShape(Circle())
                Text(FanMoodIcon.shortTitle(profile)).font(theme.font(0.68, weight: isOn ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(QuietText()))
            }
        }
        .buttonStyle(PressStyle())
        .help(profile.title)
        .accessibilityLabel(profile.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Mantle's own icon for each fan mood: a fan with a small badge saying what it's for
/// (a laptop for working, play for videos, sparkles for AI, a flame for gaming, wind for
/// full blast). Automatic is the Apple logo alone: macOS is in charge.
struct FanMoodIcon: View {
    let profile: FanMode.Profile
    var tint: Color = .primary
    /// The badge's background: the circle it sits on (white on a chosen button), so it
    /// doesn't show as a dark blot there in dark mode. nil: the window background.
    var badgeFill: Color? = nil

    static func shortTitle(_ p: FanMode.Profile) -> String {
        switch p {
        case .automatic: return "macOS"
        case .everyday: return "Working"
        case .videos: return "Videos"
        case .aiWork: return "AI"
        case .heavyLoad: return "Gaming"
        case .max: return "Blast"
        case .manual: return "Manual"
        case .custom: return "Custom"
        }
    }

    private var badge: String? {
        switch profile {
        case .everyday: return "laptopcomputer"
        case .videos: return "play.fill"
        case .aiWork: return "sparkles"
        case .heavyLoad: return "flame.fill"
        case .max: return "wind"
        case .manual: return "slider.horizontal.3"
        case .custom: return "chart.xyaxis.line"
        case .automatic: return nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                if profile == .automatic {
                    Image(systemName: "apple.logo").font(.system(size: s * 0.36, weight: .semibold))
                } else {
                    Image(systemName: profile == .max ? "fan.fill" : "fan")
                        .font(.system(size: s * 0.34, weight: .semibold))
                        .offset(x: -s * 0.05, y: -s * 0.04)
                    if let badge {
                        Image(systemName: badge)
                            // The laptop glyph is wide: a little smaller so it stays inside the badge.
                            .font(.system(size: s * (badge == "laptopcomputer" ? 0.13 : 0.17), weight: .bold))
                            .frame(width: s * 0.3, height: s * 0.3)
                            .background {
                                if let badgeFill { Circle().fill(badgeFill) }
                                else { Circle().fill(.background.opacity(0.9)) }
                            }
                            .overlay(Circle().strokeBorder(tint.opacity(0.35), lineWidth: 0.75))
                            .offset(x: s * 0.17, y: s * 0.15)
                    }
                }
            }
            .foregroundStyle(tint)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}
