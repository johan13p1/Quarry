import Foundation
import Observation

/// Ein abgeschlossener Zug. Die Einheit ist das Token — das ist, was die
/// Endpunkte zurückmelden. Was ein Token kostet, weiß nur der jeweilige
/// Anbieter, darum steht hier kein Geldbetrag.
struct UsageEvent: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var date: Date = Date()
    var model: String
    var inputTokens: Int
    var outputTokens: Int
    var seconds: TimeInterval

    var totalTokens: Int { inputTokens + outputTokens }
}

/// Zeitraum, über den die Übersicht rechnet.
enum UsageRange: String, CaseIterable, Identifiable {
    case all
    case month
    case week

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .month: return "30d"
        case .week: return "7d"
        }
    }

    /// `nil` heißt: alles, was da ist.
    var days: Int? {
        switch self {
        case .all: return nil
        case .month: return 30
        case .week: return 7
        }
    }
}

/// Ausgewertete Nutzung für einen Zeitraum.
struct UsageSummary {
    var requests = 0
    var inputTokens = 0
    var outputTokens = 0
    var activeDays = 0
    var longestStreak = 0
    var peakHour: Int?
    var topModel: String?
    var firstDay: Date?
    /// Tagesbeginn → Token an diesem Tag.
    var daily: [Date: Int] = [:]

    var totalTokens: Int { inputTokens + outputTokens }
    var busiestDay: Int { daily.values.max() ?? 0 }
}

/// Sammelt, was die Modelle gekostet haben, und legt es neben dem Verlauf ab.
@Observable
@MainActor
final class UsageStore {
    private(set) var events: [UsageEvent] = []

    init() {
        events = Persistence.load([UsageEvent].self, from: Persistence.usageFile) ?? []
    }

    /// Hängt einen Zug an. Züge ohne gemeldete Token — etwa weil ein Endpunkt
    /// keine Zählung mitschickt — werden übergangen, sonst stünden dort lauter
    /// Nullen in der Liste.
    func record(model: String, inputTokens: Int, outputTokens: Int, seconds: TimeInterval) {
        guard inputTokens > 0 || outputTokens > 0 else { return }
        events.append(
            UsageEvent(
                model: model,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                seconds: seconds))
        Persistence.save(events, to: Persistence.usageFile)
    }

    var totalTokens: Int {
        events.reduce(0) { $0 + $1.totalTokens }
    }

    func summary(for range: UsageRange, calendar: Calendar = .current) -> UsageSummary {
        let today = calendar.startOfDay(for: Date())
        let cutoff = range.days.flatMap {
            calendar.date(byAdding: .day, value: -($0 - 1), to: today)
        }
        let scope = cutoff.map { start in events.filter { $0.date >= start } } ?? events

        var summary = UsageSummary()
        summary.requests = scope.count

        var hours: [Int: Int] = [:]
        var models: [String: Int] = [:]

        for event in scope {
            summary.inputTokens += event.inputTokens
            summary.outputTokens += event.outputTokens

            let day = calendar.startOfDay(for: event.date)
            summary.daily[day, default: 0] += event.totalTokens
            hours[calendar.component(.hour, from: event.date), default: 0] += 1
            models[event.model, default: 0] += event.totalTokens
        }

        summary.activeDays = summary.daily.count
        summary.firstDay = summary.daily.keys.min()
        summary.peakHour = hours.max { lhs, rhs in
            // Bei Gleichstand gewinnt die frühere Stunde, sonst springt die
            // Anzeige bei jedem Neuzeichnen.
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        }?.key
        summary.topModel = models.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        }?.key
        summary.longestStreak = Self.longestStreak(in: summary.daily.keys, calendar: calendar)
        return summary
    }

    /// Längste Kette aufeinanderfolgender Tage.
    private static func longestStreak(
        in days: some Collection<Date>, calendar: Calendar
    ) -> Int {
        let sorted = days.sorted()
        guard !sorted.isEmpty else { return 0 }

        var longest = 1
        var current = 1
        for (previous, day) in zip(sorted, sorted.dropFirst()) {
            let gap = calendar.dateComponents([.day], from: previous, to: day).day ?? 0
            current = gap == 1 ? current + 1 : 1
            longest = max(longest, current)
        }
        return longest
    }
}
