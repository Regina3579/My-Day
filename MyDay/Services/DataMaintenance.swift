import Foundation
import SwiftData
import UIKit

/// Everyday data chores shared by several screens.
@MainActor
enum TaskActions {
    /// Ticks a to-do on or off. Finishing a repeating to-do creates its next occurrence.
    /// Ticking plays the soft "ting" (the all-done chime for the day's last to-do).
    static func toggle(_ task: TaskItem, in context: ModelContext) {
        task.isCompleted.toggle()
        task.completedAt = task.isCompleted ? Date() : nil
        if task.isCompleted {
            CompletionFeedback.completed(finishingAll: !hasOpenTasks(on: task.date, in: context))
        } else {
            Haptics.tap()
        }
        ReminderCenter.sync(task)
        if task.isCompleted {
            scheduleNextOccurrence(of: task, in: context)
        }
    }

    /// Whether `day` still has a to-do that isn't done. (The day's to-dos are checked in
    /// memory, so a tick that isn't saved yet counts.)
    private static func hasOpenTasks(on day: Date, in context: ModelContext) -> Bool {
        let start = day.startOfDay
        let end = start.nextDay
        let sameDay = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.date >= start && $0.date < end })
        return ((try? context.fetch(sameDay)) ?? []).contains { !$0.isCompleted }
    }

    static func delete(_ task: TaskItem, in context: ModelContext) {
        ReminderCenter.cancel(taskID: task.id)
        context.delete(task)
    }

    /// Turns a to-do into one of the day's priorities (added at the top of the list).
    static func moveToPriority(_ task: TaskItem, in context: ModelContext) {
        let start = task.date.startOfDay
        let end = start.nextDay
        let sameDay = FetchDescriptor<Priority>(predicate: #Predicate { $0.date >= start && $0.date < end })
        let nextOrder = Priority.topOrder(among: (try? context.fetch(sameDay)) ?? [])
        let priority = Priority(title: task.title, date: start, order: nextOrder)
        // A starred to-do stays starred.
        priority.isImportant = task.isImportant
        context.insert(priority)
        delete(task, in: context)
    }

    /// Adds one to-do per title to `day`, above the ones already there, in the order given.
    /// `steps[i]`, when given, become the steps of the to-do `titles[i]`.
    static func add(titles: [String], steps: [[String]] = [], category: TaskCategory, to day: Date,
                    in context: ModelContext) {
        let top = TaskItem.newestFirstOrder()
        for (index, title) in titles.enumerated() {
            let task = TaskItem(title: title, category: category, date: day)
            task.sortOrder = top - Double(titles.count - index)
            if steps.indices.contains(index), !steps[index].isEmpty {
                task.steps = steps[index]
                task.stepsDone = Array(repeating: false, count: steps[index].count)
            }
            context.insert(task)
        }
    }

    private static func scheduleNextOccurrence(of task: TaskItem, in context: ModelContext) {
        let rule = task.repeatOption
        guard let nextDay = rule.nextDate(after: task.date) else { return }
        let start = nextDay.startOfDay
        let end = start.nextDay
        let series = task.seriesID
        let existing = FetchDescriptor<TaskItem>(
            predicate: #Predicate { $0.seriesID == series && $0.date >= start && $0.date < end }
        )
        guard ((try? context.fetchCount(existing)) ?? 0) == 0 else { return }

        let next = TaskItem(
            title: task.title,
            notes: task.notes,
            category: task.category,
            date: start,
            time: task.time.map { start.atTime(of: $0) },
            reminderEnabled: task.reminderEnabled,
            reminderDate: task.reminderDate.flatMap { rule.nextDate(after: $0) },
            repeatOption: rule,
            seriesID: series
        )
        context.insert(next)
        next.customCategory = task.customCategory
        next.isImportant = task.isImportant
        // The same steps, none ticked yet.
        next.steps = task.steps
        ReminderCenter.sync(next)
    }
}

/// Moves unfinished to-dos and priorities from earlier days onto today.
enum DayRollover {
    @MainActor
    static func carryOver(into today: Date, context: ModelContext) {
        let start = today.startOfDay
        let now = Date()

        let staleTasks = FetchDescriptor<TaskItem>(
            predicate: #Predicate { $0.isCompleted == false && $0.date < start }
        )
        for task in (try? context.fetch(staleTasks)) ?? [] {
            task.date = start
            task.time = task.time.map { start.atTime(of: $0) }
            if task.reminderEnabled, let reminder = task.reminderDate, reminder < now {
                if task.repeatOption == .never {
                    task.reminderEnabled = false
                } else {
                    task.reminderDate = nextFutureReminder(from: reminder, rule: task.repeatOption, now: now)
                    ReminderCenter.sync(task)
                }
            }
        }

        let stalePriorities = FetchDescriptor<Priority>(
            predicate: #Predicate { $0.isCompleted == false && $0.date < start }
        )
        let moving = (try? context.fetch(stalePriorities)) ?? []
        guard !moving.isEmpty else { return }
        let end = start.nextDay
        let todays = FetchDescriptor<Priority>(predicate: #Predicate { $0.date >= start && $0.date < end })
        var nextOrder = ((try? context.fetch(todays)) ?? []).map(\.order).max().map { $0 + 1 } ?? 0
        for priority in moving.sorted(by: { ($0.date, $0.order) < ($1.date, $1.order) }) {
            priority.date = start
            priority.order = nextOrder
            nextOrder += 1
        }
    }

    private static func nextFutureReminder(from date: Date, rule: RepeatOption, now: Date) -> Date? {
        var candidate: Date? = date
        while let current = candidate, current <= now {
            candidate = rule.nextDate(after: current)
        }
        return candidate
    }
}

/// The app starts empty. Earlier versions added a few example to-dos, a priority and a
/// welcome journal page on first launch; this removes them once, so an existing install
/// becomes blank too. Only unchanged examples are removed: anything renamed is kept.
enum SampleContent {
    /// Every example to-do title any earlier version added.
    private static let taskTitles: Set<String> = [
        "Tap the circle to finish a to-do ✓",
        "Tick the box to finish a to-do ✓",
        "Star a to-do to make it today's priority ⭐",
        "Drink 8 glasses of water 💧",
        "Write my first journal page 📔",
        "Buy fresh flowers 🌷"
    ]
    private static let priorityTitle = "Do the one thing that matters most ⭐"
    private static let journalTitle = "Welcome to My Day 💖"
    private static let journalOpening = "This is my little place for plans, priorities and beautiful moments."

    @MainActor
    static func removeIfNeeded(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Prefs.didRemoveSamples) else { return }
        defaults.set(true, forKey: Prefs.didRemoveSamples)
        // Only installs that were given the examples have anything to remove.
        guard defaults.bool(forKey: Prefs.didSeedWelcome) else { return }

        for task in (try? context.fetch(FetchDescriptor<TaskItem>())) ?? [] where taskTitles.contains(task.title) {
            TaskActions.delete(task, in: context)
        }
        for priority in (try? context.fetch(FetchDescriptor<Priority>())) ?? [] where priority.title == priorityTitle {
            context.delete(priority)
        }
        for entry in (try? context.fetch(FetchDescriptor<JournalEntry>())) ?? []
        where entry.title == journalTitle && entry.body.hasPrefix(journalOpening) {
            context.delete(entry)
        }
    }
}

/// Shrinks picked photos so the journal stays light.
enum PhotoProcessor {
    struct Output: Sendable {
        let photo: Data
        let thumbnail: Data
    }

    static func prepare(_ data: Data) -> Output? {
        guard let image = UIImage(data: data),
              let photo = resized(image, maxSide: 1600).jpegData(compressionQuality: 0.82),
              let thumbnail = resized(image, maxSide: 360).jpegData(compressionQuality: 0.75)
        else { return nil }
        return Output(photo: photo, thumbnail: thumbnail)
    }

    /// Redraws the image upright and no larger than `maxSide` pixels.
    private static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let factor = min(1, maxSide / max(pixelWidth, pixelHeight))
        let target = CGSize(width: (pixelWidth * factor).rounded(), height: (pixelHeight * factor).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
