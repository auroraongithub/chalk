import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct ChalkWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LectureLiveActivity()
    }
}

struct LectureLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LectureActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Clock(state: context.state, font: .system(.title2, design: .serif, weight: .bold))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Bars(values: context.state.bars, count: 12)
                        .frame(width: 64, height: 22)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.subject)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            if !context.state.lastLine.isEmpty {
                                Text(context.state.lastLine)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        MarkButton()
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Circle().fill(.red).frame(width: 8, height: 8).padding(.leading, 2)
            } compactTrailing: {
                Text(timerInterval: context.state.started...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: 48)
            } minimal: {
                Circle().fill(.red).frame(width: 8, height: 8)
            }
        }
    }
}

/// Red dot and the running time, like the recording screen.
private struct Clock: View {
    let state: LectureActivityAttributes.ContentState
    let font: Font

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(state.paused ? Color.secondary : Color.red).frame(width: 9, height: 9)
            Text(timerInterval: state.started...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .font(font)
        }
    }
}

/// The last few seconds of sound, newest on the right, so it's clear the class is being picked up.
private struct Bars: View {
    let values: [Double]
    let count: Int

    var body: some View {
        let v = Array(([Double](repeating: 0, count: max(0, count - values.count)) + values).suffix(count))
        GeometryReader { g in
            let w = g.size.width / CGFloat(count)
            HStack(alignment: .center, spacing: w * 0.4) {
                ForEach(v.indices, id: \.self) { i in
                    Capsule()
                        .fill(.primary.opacity(i == v.count - 1 ? 1 : 0.55))
                        .frame(width: w * 0.6, height: max(3, g.size.height * CGFloat(0.12 + 0.88 * v[i])))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

private struct MarkButton: View {
    var body: some View {
        Button(intent: MarkIntent()) {
            Image(systemName: "flag")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Flag this moment")
    }
}

struct LockScreenView: View {
    let context: ActivityViewContext<LectureActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.subject)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Clock(state: context.state, font: .system(.title, design: .serif, weight: .bold))
                }
                Spacer(minLength: 12)
                Bars(values: context.state.bars, count: 16)
                    .frame(width: 84, height: 26)
                MarkButton()
            }
            if !context.state.lastLine.isEmpty {
                Text(context.state.lastLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
    }
}
