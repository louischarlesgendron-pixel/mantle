import SwiftUI
import MantleCore

/// Fan control used by both the Fans page in the panel and Settings > Fans:
/// profiles, the RPM/% display switch, and per-fan automatic or manual speed.
struct FanProfilePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
                           GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let current = model.settings.fanMode.profile
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(FanMode.Profile.allCases) { profile in
                    Button { choose(profile) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: profile.symbol).font(.system(size: 15, weight: .medium))
                            Text(profile.title).font(theme.font(0.8, weight: .semibold)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .foregroundStyle(profile == current ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(profile == current ? theme.accentColor : Color.primary.opacity(0.07)))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(profile.detail)
                    .accessibilityAddTraits(profile == current ? .isSelected : [])
                }
            }
            Text(current.detail).font(theme.font(0.82)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .curve(let curve) = model.settings.fanMode {
                Live { FanCurvePreview(curve: curve, celsius: model.hottestCPU) }
                    .frame(height: 86)
            }
            FanHelperNotice()
        }
    }

    private func choose(_ profile: FanMode.Profile) { model.setFanProfile(profile) }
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
            return model.fanHelperOutdated
                ? ("The fan helper is out of date. Update it in Settings > Fans.", "arrow.triangle.2.circlepath", .orange)
                : nil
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
            .font(theme.font(0.75)).foregroundStyle(.secondary).monospacedDigit()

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
                .font(theme.font(0.7)).foregroundStyle(.secondary).monospacedDigit()
                .offset(y: h + 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fan curve")
    }
}

extension AppModel {
    /// Switches to a named fan profile.
    func setFanProfile(_ profile: FanMode.Profile) {
        switch profile {
        case .automatic: settings.fanMode = .automatic
        case .quiet: settings.fanMode = .curve(.quiet)
        case .balanced: settings.fanMode = .curve(.balanced)
        case .cool: settings.fanMode = .curve(.cool)
        case .max: settings.fanMode = .fullSpeed
        case .manual:
            guard settings.fanMode.profile != .manual else { return }
            // Bring back the last manual settings. With none, every fan starts on automatic,
            // so picking Manual alone never changes a fan's speed.
            settings.fanMode = .manual(settings.lastManualFans)
        }
    }
}
