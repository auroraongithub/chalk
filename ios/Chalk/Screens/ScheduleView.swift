import SwiftData
import SwiftUI

/// A subject's weekly meetings: the days it meets, a time for each day, and a reminder to record.
struct ScheduleView: View {
    @Bindable var subject: Subject
    @Environment(\.modelContext) private var ctx
    @Query private var allSubjects: [Subject]
    @State private var times: [ClassTime] = []
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section("Days") {
                HStack(spacing: 0) {
                    ForEach(Timetable.weekOrder, id: \.self) { d in
                        let on = times.contains { $0.weekday == d }
                        Button { toggle(d) } label: {
                            Text(Timetable.dayLetter(d))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(on ? Color(.systemBackground) : .primary)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(on ? Color(.label) : Color(.tertiarySystemFill)))
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Timetable.dayName(d))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(times, id: \.weekday) { t in
                Section(Timetable.dayName(t.weekday)) {
                    DatePicker("Starts", selection: binding(t.weekday, \.start), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: binding(t.weekday, \.end), displayedComponents: .hourAndMinute)
                }
            }
            Section {
                Toggle("Remind me to record", isOn: Binding(
                    get: { subject.remind && !times.isEmpty },
                    set: { on in
                        subject.remind = on
                        save()
                        if on { Task { _ = await Notify.requestPermission() } }
                    }))
                .disabled(times.isEmpty)
            }
            if !times.isEmpty {
                Section {
                    Button("Clear Schedule", role: .destructive) { confirmClear = true }
                        .frame(maxWidth: .infinity)
                        .confirmationDialog("Remove the days and times?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Clear Schedule", role: .destructive) {
                                withAnimation { times = [] }
                                save()
                            }
                        }
                }
            }
        }
        .navigationTitle("Schedule")
        .navigationBarTitleDisplayMode(.inline)
        .page()
        .onAppear { times = subject.schedule }
    }

    private func toggle(_ d: Int) {
        withAnimation(.smooth(duration: 0.25)) {
            if let i = times.firstIndex(where: { $0.weekday == d }) {
                times.remove(at: i)
            } else {
                // a new day starts with the time of the day before it, or 9:00 to 10:30
                let like = times.last ?? ClassTime(weekday: d, start: 9 * 60, end: 10 * 60 + 30)
                times.append(ClassTime(weekday: d, start: like.start, end: like.end))
                times.sort { ($0.weekday + 5) % 7 < ($1.weekday + 5) % 7 }
            }
        }
        save()
    }

    private func binding(_ weekday: Int, _ kp: WritableKeyPath<ClassTime, Int>) -> Binding<Date> {
        Binding(
            get: {
                let m = times.first { $0.weekday == weekday }?[keyPath: kp] ?? 0
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: .now) ?? .now
            },
            set: { d in
                guard let i = times.firstIndex(where: { $0.weekday == weekday }) else { return }
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                times[i][keyPath: kp] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                // keep the end after the start
                if times[i].end <= times[i].start { times[i].end = min(times[i].start + 90, 23 * 60 + 59) }
                save()
            })
    }

    private func save() {
        subject.schedule = times
        try? ctx.save()
        Reminders.refresh(allSubjects)
    }
}
