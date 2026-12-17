import Foundation
import UserNotifications

/// One weekly meeting of a subject: a weekday (Calendar numbering, 1 = Sunday) and minutes from midnight.
struct ClassTime: Codable, Hashable {
    var weekday: Int
    var start: Int
    var end: Int

    var startText: String { Self.text(start) }
    var endText: String { Self.text(end) }

    static func text(_ minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let d = Calendar.current.date(from: c) ?? .now
        return d.formatted(date: .omitted, time: .shortened)
    }
}

/// Which subject is on now, which is next, and the reminders at class time.
enum Timetable {
    /// A class counts as "on" from 15 minutes before it starts to 15 minutes after it ends.
    static let slack = 15

    /// Days in the order a school week is read: Monday first.
    static let weekOrder = [2, 3, 4, 5, 6, 7, 1]

    static func dayLetter(_ weekday: Int) -> String {
        ["S", "M", "T", "W", "T", "F", "S"][(weekday - 1) % 7]
    }

    static func dayName(_ weekday: Int) -> String {
        Calendar.current.weekdaySymbols[(weekday - 1) % 7]
    }

    static func shortDay(_ weekday: Int) -> String {
        Calendar.current.shortWeekdaySymbols[(weekday - 1) % 7]
    }

    /// "Mon, Thu" for a subject's row.
    static func summary(_ times: [ClassTime]) -> String {
        let days = weekOrder.filter { d in times.contains { $0.weekday == d } }
        return days.map(shortDay).joined(separator: ", ")
    }

    /// The meeting that's on at `date`, if any, with the subject it belongs to.
    static func now<S>(_ items: [(S, [ClassTime])], at date: Date = .now, calendar: Calendar = .current) -> (S, ClassTime)? {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let wd = c.weekday else { return nil }
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        var best: (S, ClassTime, Int)?
        for (s, times) in items {
            for t in times where t.weekday == wd && m >= t.start - slack && m <= t.end + slack {
                let distance = abs(m - t.start)
                if best == nil || distance < best!.2 { best = (s, t, distance) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// The next meeting after `date` within a week.
    static func next<S>(_ items: [(S, [ClassTime])], after date: Date = .now, calendar: Calendar = .current) -> (S, Date)? {
        var best: (S, Date)?
        for (s, times) in items {
            for t in times {
                var c = DateComponents()
                c.weekday = t.weekday
                c.hour = t.start / 60
                c.minute = t.start % 60
                guard let d = calendar.nextDate(after: date, matching: c, matchingPolicy: .nextTime) else { continue }
                if best == nil || d < best!.1 { best = (s, d) }
            }
        }
        return best
    }

    /// "Physics 2 at 1:00 PM" today, "Physics 2 on Thu at 1:00 PM" later in the week.
    static func nextText(name: String, at d: Date, now: Date = .now) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(d, inSameDayAs: now) { return "Next class: \(name) at \(time)" }
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now), Calendar.current.isDate(d, inSameDayAs: tomorrow) {
            return "Next class: \(name) tomorrow at \(time)"
        }
        return "Next class: \(name) on \(d.formatted(.dateTime.weekday(.abbreviated))) at \(time)"
    }

    // MARK: reminders

    static let prefix = "class-"

    struct Reminder {
        var key: String
        var name: String
        var times: [ClassTime]
    }

    /// Replaces every class-time reminder with the ones asked for now.
    static func updateReminders(_ subjects: [Reminder]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
        for s in subjects {
            for t in s.times {
                let c = UNMutableNotificationContent()
                c.title = "\(s.name) starts now"
                c.body = "Tap to record."
                c.sound = .default
                c.userInfo = ["start": s.key]
                var when = DateComponents()
                when.weekday = t.weekday
                when.hour = t.start / 60
                when.minute = t.start % 60
                let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
                let id = prefix + s.key + "-\(t.weekday)"
                try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
            }
        }
    }
}

extension Subject {
    var schedule: [ClassTime] {
        get { (try? JSONDecoder().decode([ClassTime].self, from: scheduleData)) ?? [] }
        set { scheduleData = (try? JSONEncoder().encode(newValue.sorted { ($0.weekday + 5) % 7 < ($1.weekday + 5) % 7 })) ?? Data() }
    }
}

@MainActor
enum Reminders {
    /// Re-reads every subject's schedule and sets the reminders that are turned on.
    static func refresh(_ subjects: [Subject]) {
        let list = subjects.filter { $0.remind && !$0.schedule.isEmpty }
            .map { Timetable.Reminder(key: $0.cardKey, name: $0.name, times: $0.schedule) }
        Task { await Timetable.updateReminders(list) }
    }
}
