import Foundation
import SwiftData

/// A reusable to-do list: a starter (see `TemplateBlueprint`) or one the person made. Every
/// template can be edited and deleted.
@Model
final class TaskTemplate {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = "✨"
    var categoryRaw: String = "personal"
    var items: [String] = []
    /// Which of `items` are ticked done, by position (a missing value is not done).
    var itemsDone: [Bool] = []
    var createdAt: Date = Date()
    /// Which starter template this began as ("" for one the person made).
    var starterID: String = ""
    /// Its place in Templates (press and hold a card to move it); ties keep the order they
    /// were made in.
    var sortOrder: Double = 0
    /// Each to-do's steps (＋ Add Step), by position: one small JSON text per to-do (a missing
    /// or empty value means no steps). Added in 1.0.1.
    var itemSteps: [String] = []

    init(name: String, emoji: String, category: TaskCategory, items: [String]) {
        self.id = UUID()
        self.name = name
        self.emoji = emoji
        self.categoryRaw = category.rawValue
        self.items = items
        self.createdAt = Date()
    }

    var category: TaskCategory {
        get { TaskCategory(storedValue: categoryRaw) }
        set { categoryRaw = newValue.rawValue }
    }

    func isDone(_ index: Int) -> Bool {
        itemsDone.indices.contains(index) && itemsDone[index]
    }

    func setDone(_ index: Int, _ isDone: Bool) {
        guard items.indices.contains(index) else { return }
        var done = itemsDone
        if done.count < items.count {
            done += Array(repeating: false, count: items.count - done.count)
        }
        done[index] = isDone
        itemsDone = Array(done.prefix(items.count))
    }

    /// How many of the to-dos are ticked done.
    var doneCount: Int {
        items.indices.filter { isDone($0) }.count
    }

    /// Unticks every to-do and step, ready to go through the list again.
    func untickAll() {
        itemsDone = []
        for index in items.indices where !steps(at: index).titles.isEmpty {
            var list = steps(at: index)
            list.done = []
            setSteps(list, at: index)
        }
    }

    /// The steps of the to-do at `index`.
    func steps(at index: Int) -> TemplateSteps {
        guard itemSteps.indices.contains(index) else { return TemplateSteps() }
        return TemplateSteps(stored: itemSteps[index])
    }

    func setSteps(_ list: TemplateSteps, at index: Int) {
        guard items.indices.contains(index) else { return }
        var all = itemSteps
        if all.count < items.count {
            all += Array(repeating: "", count: items.count - all.count)
        }
        all[index] = list.stored
        itemSteps = Array(all.prefix(items.count))
    }
}

/// The steps inside one of a template's to-dos, with which are ticked done.
struct TemplateSteps: Codable, Equatable {
    var titles: [String] = []
    /// By position; a missing value is not done.
    var done: [Bool] = []

    init(titles: [String] = [], done: [Bool] = []) {
        self.titles = titles
        self.done = done
    }

    init(stored: String) {
        let decoded = stored.isEmpty ? nil : stored.data(using: .utf8)
            .flatMap { try? JSONDecoder().decode(TemplateSteps.self, from: $0) }
        self = decoded ?? TemplateSteps(titles: [], done: [])
    }

    /// As saved in `TaskTemplate.itemSteps` ("" when there are none).
    var stored: String {
        guard !titles.isEmpty, let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func isDone(_ index: Int) -> Bool {
        done.indices.contains(index) && done[index]
    }

    var doneCount: Int {
        titles.indices.filter { isDone($0) }.count
    }

    mutating func setDone(_ index: Int, _ value: Bool) {
        guard titles.indices.contains(index) else { return }
        if done.count < titles.count {
            done += Array(repeating: false, count: titles.count - done.count)
        }
        done[index] = value
        done = Array(done.prefix(titles.count))
    }

    mutating func remove(at index: Int) {
        guard titles.indices.contains(index) else { return }
        titles.remove(at: index)
        if done.indices.contains(index) { done.remove(at: index) }
    }
}

/// One of the six starter templates (in the order of Templates' design). They are copied into the store once (see
/// `TemplateLibrary`), so they can be edited and deleted like the person's own.
struct TemplateBlueprint {
    let id: String
    let name: String
    let emoji: String
    let category: TaskCategory
    let items: [String]

    static let starters: [TemplateBlueprint] = [
        TemplateBlueprint(id: "morning", name: "Morning Routine", emoji: "🌅", category: .personal,
                          items: ["Drink a glass of water", "Stretch for 5 minutes", "Make the bed",
                                  "Healthy breakfast", "Plan my day"]),
        TemplateBlueprint(id: "workout", name: "Workout Routine", emoji: "🏋️", category: .health,
                          items: ["Warm up for 5 minutes", "20 squats", "10 push-ups",
                                  "30-second plank", "Cool down and stretch"]),
        TemplateBlueprint(id: "travel", name: "Travel Checklist", emoji: "✈️", category: .personal,
                          items: ["Passport and tickets", "Phone charger", "Clothes and toiletries",
                                  "Medicines", "Book a ride to the airport"]),
        TemplateBlueprint(id: "study", name: "Study Session", emoji: "📚", category: .learning,
                          items: ["Review my notes", "Read one chapter", "Practice questions",
                                  "Make flashcards", "Take a short break"]),
        TemplateBlueprint(id: "cleaning", name: "Home Cleaning", emoji: "🧹", category: .personal,
                          items: ["Tidy the living room", "Clean the kitchen", "Do the laundry",
                                  "Vacuum the floors", "Take out the trash"]),
        TemplateBlueprint(id: "grocery", name: "Grocery Shopping", emoji: "🛒", category: .shopping,
                          items: ["Milk", "Eggs", "Vegetables", "Fruits", "Bread"])
    ]
}

/// The starter templates in the store: added once, and brought back on request.
@MainActor
enum TemplateLibrary {
    /// Adds the starters the first time (one deleted later stays deleted).
    static func seedIfNeeded(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Prefs.didSeedTemplates) else { return }
        defaults.set(true, forKey: Prefs.didSeedTemplates)
        restoreStarters(in: context)
    }

    /// Adds back any starter that isn't there (edited ones are kept as they are).
    static func restoreStarters(in context: ModelContext) {
        let present = Set(((try? context.fetch(FetchDescriptor<TaskTemplate>())) ?? []).map(\.starterID))
        for (index, starter) in TemplateBlueprint.starters.enumerated() where !present.contains(starter.id) {
            let template = TaskTemplate(name: starter.name, emoji: starter.emoji, category: starter.category,
                                        items: starter.items)
            template.starterID = starter.id
            // Listed first, in their usual order, before the person's own.
            template.createdAt = Date(timeIntervalSinceReferenceDate: Double(index))
            template.sortOrder = Double(index) - 1000
            context.insert(template)
        }
    }

    /// The place after the last template, for a new one.
    static func nextSortOrder(in context: ModelContext) -> Double {
        var last = FetchDescriptor<TaskTemplate>(sortBy: [SortDescriptor(\.sortOrder, order: .reverse)])
        last.fetchLimit = 1
        return ((try? context.fetch(last))?.first?.sortOrder ?? 0) + 1
    }

    /// Moves `template` to where `target` is (the templates between shift over by one).
    static func move(_ template: TaskTemplate, to target: TaskTemplate, in ordered: [TaskTemplate]) {
        guard template != target,
              let from = ordered.firstIndex(of: template),
              let to = ordered.firstIndex(of: target)
        else { return }
        // It takes the target's place; the ones in between shift over by one.
        var reordered = ordered
        reordered.insert(reordered.remove(at: from), at: to)
        for (index, item) in reordered.enumerated() {
            item.sortOrder = Double(index)
        }
    }

    /// Keeps one copy of each starter. Installed again with Sync with iCloud on, My Day adds the
    /// starters before iCloud brings back the ones saved earlier. The copy kept is the one the
    /// person changed or moved, or else the same one on every device (by id), so two devices
    /// tidying up at once keep the same copy.
    static func removeDuplicateStarters(in context: ModelContext) {
        let starters = (try? context.fetch(FetchDescriptor<TaskTemplate>(predicate: #Predicate { $0.starterID != "" }))) ?? []
        for copies in Dictionary(grouping: starters, by: \.starterID).values where copies.count > 1 {
            let kept = copies.min { first, second in
                let (firstChanged, secondChanged) = (isChanged(first), isChanged(second))
                return firstChanged != secondChanged ? firstChanged : first.id.uuidString < second.id.uuidString
            }
            for copy in copies where copy !== kept {
                context.delete(copy)
            }
        }
    }

    /// Whether a starter is no longer as it was added: renamed, edited, moved or ticked.
    private static func isChanged(_ template: TaskTemplate) -> Bool {
        guard let index = TemplateBlueprint.starters.firstIndex(where: { $0.id == template.starterID }) else {
            return true
        }
        let starter = TemplateBlueprint.starters[index]
        return template.name != starter.name || template.emoji != starter.emoji
            || template.categoryRaw != starter.category.rawValue || template.items != starter.items
            || template.sortOrder != Double(index) - 1000 || template.itemsDone.contains(true)
    }

    static func isMissingStarters(among templates: [TaskTemplate]) -> Bool {
        let present = Set(templates.map(\.starterID))
        return TemplateBlueprint.starters.contains { !present.contains($0.id) }
    }
}
