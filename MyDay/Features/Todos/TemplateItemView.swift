import SwiftUI

/// One of a template's to-dos, opened by tapping its name in the template: rename it, tick it
/// done with its tick box, and add, tick, rewrite or remove its steps (＋ Add Step). Changes are
/// kept as they are made. Add to My Day adds this to-do with its steps.
struct TemplateItemView: View {
    let template: TaskTemplate
    let index: Int
    /// Adds this to-do (with its steps) to the day.
    let onAdd: () -> Void

    @State private var isAddingStep = false
    @State private var newStep = ""
    @State private var justAdded = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case title, step(Int), newStep
    }

    private var tint: RowTint { RowTint.at(index) }
    private var steps: TemplateSteps { template.steps(at: index) }
    private var isDone: Bool { template.isDone(index) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                titleRow
                    .padding(.bottom, 8)
                if !steps.titles.isEmpty {
                    SheetLabel(text: "Steps · \(steps.doneCount) of \(steps.titles.count)")
                    ForEach(steps.titles.indices, id: \.self) { stepIndex in
                        stepRow(stepIndex)
                    }
                }
                if isAddingStep {
                    newStepField
                }
                addStepButton
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .animation(.snappy, value: steps.titles.count)
            .animation(.snappy, value: isAddingStep)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: add) {
                Text(justAdded ? "Added to My Day ✓" : "Add to My Day ✨")
            }
            .buttonStyle(PillButtonStyle())
            .disabled(justAdded)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .accessibilityHint("Adds this to-do and its steps to the day")
        }
        .navigationTitle("To-Do")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: commitNewStep)
    }

    // MARK: The to-do

    /// The tick box (the only thing that ticks the to-do done) and its name, which can be
    /// rewritten here.
    private var titleRow: some View {
        HStack(spacing: 4) {
            Button(action: toggleDone) {
                CheckBubble(isOn: isDone, tint: tint.accent, size: 28)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(template.items[safe: index] ?? "")
            .accessibilityValue(isDone ? "Done" : "Not done")
            .accessibilityHint(isDone ? "Marks the to-do as not done" : "Marks the to-do as done")

            TextField("To-do", text: titleBinding, axis: .vertical)
                .font(.rounded(.title3, weight: .bold))
                .foregroundStyle(isDone ? Palette.inkSoft.opacity(0.75) : Palette.ink)
                .strikethrough(isDone, color: tint.accent.opacity(0.7))
                .focused($focus, equals: .title)
                .submitLabel(.done)
                .onSubmit { focus = nil }
                .padding(.vertical, 12)
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [tint.fill.opacity(0.75), tint.fill],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint.edge, lineWidth: 1.2))
        .shadow(color: tint.edge.opacity(0.45), radius: 6, x: 0, y: 3)
    }

    /// The to-do's name; a blank name is not kept (the old one stays).
    private var titleBinding: Binding<String> {
        Binding(get: { template.items[safe: index] ?? "" },
                set: { text in
                    guard template.items.indices.contains(index), !text.trimmed.isEmpty else { return }
                    template.items[index] = text.replacingOccurrences(of: "\n", with: " ")
                })
    }

    // MARK: Steps

    private func stepRow(_ stepIndex: Int) -> some View {
        let done = steps.isDone(stepIndex)
        return HStack(spacing: 6) {
            Button {
                var list = steps
                list.setDone(stepIndex, !done)
                template.setSteps(list, at: index)
                if !done {
                    CompletionFeedback.completed(finishingAll: list.doneCount == list.titles.count)
                } else {
                    Haptics.tap()
                }
            } label: {
                CheckBubble(isOn: done, tint: Palette.hotPink, size: 22)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(steps.titles[safe: stepIndex] ?? "")
            .accessibilityValue(done ? "Done" : "Not done")

            TextField("Step", text: stepBinding(stepIndex), axis: .vertical)
                .font(.rounded(.body, weight: .semibold))
                .foregroundStyle(done ? Palette.inkSoft.opacity(0.75) : Palette.ink)
                .strikethrough(done, color: Palette.hotPink.opacity(0.6))
                .focused($focus, equals: .step(stepIndex))
                .submitLabel(.done)
                .onSubmit { focus = nil }

            Button {
                var list = steps
                withAnimation(.snappy) {
                    list.remove(at: stepIndex)
                    template.setSteps(list, at: index)
                }
                Haptics.tap()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.inkSoft)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.86))
            .accessibilityLabel("Remove step")
        }
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Palette.bubblegum.opacity(0.25), lineWidth: 1))
    }

    private func stepBinding(_ stepIndex: Int) -> Binding<String> {
        Binding(get: { steps.titles[safe: stepIndex] ?? "" },
                set: { text in
                    var list = steps
                    guard list.titles.indices.contains(stepIndex), !text.trimmed.isEmpty else { return }
                    list.titles[stepIndex] = text.replacingOccurrences(of: "\n", with: " ")
                    template.setSteps(list, at: index)
                })
    }

    /// Type a step; Return adds it and leaves the field ready for the next one (Return on an
    /// empty field closes it).
    private var newStepField: some View {
        HStack(spacing: 6) {
            CheckBubble(isOn: false, tint: Palette.hotPink, size: 22)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            TextField("Next step", text: $newStep)
                .font(.rounded(.body, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .focused($focus, equals: .newStep)
                .submitLabel(.next)
                .onSubmit(addStep)
                .accessibilityLabel("New step")
        }
        .padding(.horizontal, 6)
        .padding(.trailing, 40)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Palette.hotPink.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .transition(.opacity)
    }

    /// ＋ Add Step, in pink, as on a to-do in My Day.
    private var addStepButton: some View {
        Button {
            if isAddingStep {
                addStep()
            } else {
                isAddingStep = true
            }
            focus = .newStep
            Haptics.tap()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 26)
                Text("Add Step")
                    .font(.rounded(.body, weight: .bold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.hotPink)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityHint("Adds a smaller step to this to-do")
    }

    // MARK: Actions

    private func addStep() {
        let clean = newStep.trimmed
        guard !clean.isEmpty else {
            isAddingStep = false
            focus = nil
            return
        }
        var list = steps
        list.titles.append(clean)
        template.setSteps(list, at: index)
        newStep = ""
        focus = .newStep
    }

    /// A step still being typed when the screen closes is kept.
    private func commitNewStep() {
        let clean = newStep.trimmed
        guard !clean.isEmpty, template.items.indices.contains(index) else { return }
        var list = steps
        list.titles.append(clean)
        template.setSteps(list, at: index)
        newStep = ""
    }

    private func toggleDone() {
        let finishing = !isDone
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            template.setDone(index, finishing)
        }
        if finishing {
            CompletionFeedback.completed(finishingAll: template.doneCount == template.items.count)
        } else {
            Haptics.tap()
        }
    }

    private func add() {
        commitNewStep()
        onAdd()
        Haptics.success()
        AccessibilityNotification.Announcement("Added to My Day").post()
        withAnimation(.snappy) { justAdded = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.snappy) { justAdded = false }
        }
    }
}
