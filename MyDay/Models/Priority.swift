import Foundation
import SwiftData

/// One of the few things that matter most on a given day.
@Model
final class Priority {
    var id: UUID = UUID()
    var title: String = ""
    /// Start of the day the priority belongs to.
    var date: Date = Date()
    /// Position in the day's list, lowest first. A new priority takes one less than the lowest
    /// already there, so it comes at the top (it can go below 0).
    var order: Int = 0
    var isCompleted: Bool = false
    /// Marked with the ☆ on its card; important priorities are listed first.
    var isImportant: Bool = false
    var completedAt: Date?
    var createdAt: Date = Date()

    init(title: String, date: Date, order: Int) {
        self.id = UUID()
        self.title = title
        self.date = Calendar.current.startOfDay(for: date)
        self.order = order
        self.createdAt = Date()
    }

    /// The order for a priority added now: above every one in `day`'s list.
    static func topOrder(among day: [Priority]) -> Int {
        (day.map(\.order).min() ?? 1) - 1
    }

    func toggleCompleted() {
        isCompleted.toggle()
        completedAt = isCompleted ? Date() : nil
    }
}
