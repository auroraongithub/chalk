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
                    Label(context.attributes.subject, systemImage: "waveform")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.state.started...Date.distantFuture, countsDown: false)
                        .monospacedDigit()
                        .font(.subheadline)
                        .frame(maxWidth: 70, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .top) {
                        Text(context.state.lastLine.isEmpty ? " " : context.state.lastLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(intent: MarkIntent()) {
                            Label("Mark", systemImage: "flag.fill")
                        }
                        .tint(.orange)
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            } compactTrailing: {
                Text(timerInterval: context.state.started...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            }
        }
    }
}

struct LockScreenView: View {
    let context: ActivityViewContext<LectureActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: context.state.paused ? "pause.circle.fill" : "record.circle")
                    .foregroundStyle(.red)
                Text(context.attributes.subject)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(timerInterval: context.state.started...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .font(.headline)
                    .frame(maxWidth: 80, alignment: .trailing)
            }
            HStack(alignment: .bottom) {
                Text(context.state.lastLine.isEmpty ? " " : context.state.lastLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(intent: MarkIntent()) {
                    Label("Mark", systemImage: "flag.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .tint(.orange)
            }
        }
        .padding()
    }
}
