import PhotosUI
import SwiftData
import SwiftUI

/// Which part of the task sheet opens first.
enum TaskSheetFocus: String {
    case title, when, reminder, repeatRule, photo, note
}

/// The pastel bottom sheet for adding a to-do, or seeing and changing one.
/// Only the title is required; category, date, time, reminder, repeat, photo and note are optional.
struct NewTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(MyDayPro.self) private var pro
    /// Taking or choosing a photo, by a free account: the My Day Pro pop-up.
    @State private var proOffer: ProFeature?
    private let task: TaskItem?
    private let focus: TaskSheetFocus?
    private let onSaved: ((TaskItem) -> Void)?

    @State private var title: String
    @State private var notes: String
    @State private var category: CategoryChoice
    @State private var date: Date
    @State private var hasTime: Bool
    @State private var time: Date
    @State private var reminderEnabled: Bool
    @State private var reminderDate: Date
    @State private var repeatOption: RepeatOption
    @State private var steps: [Step]
    /// ＋ Add Step was tapped: a new step's field waits under the others.
    @State private var isAddingStep = false
    @State private var newStep = ""
    /// The to-do's photos while the sheet is open, in order (the saved ones and those picked here).
    @State private var photos: [SheetPhoto]
    @State private var photosChanged: Bool
    @State private var expanded: TaskSheetFocus?
    @State private var detent: PresentationDetent

    @State private var showsTitleHint = false
    @State private var showsNotificationAlert = false
    @State private var showsCameraAlert = false
    @State private var showsPhotoError = false
    @State private var confirmDelete = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsLibrary = false
    @State private var showsCamera = false
    @State private var showsViewer = false
    /// The photo the full-size viewer opens on.
    @State private var viewerIndex = 0
    @State private var isLoadingPhoto = false
    @FocusState private var focusedField: Field?

    @AppStorage(Prefs.didShowReminderTip) private var didShowReminderTip = false
    @State private var showsReminderTip = false
    /// The Reminder row and the sheet's height, in the sheet's space (for the reminder tip).
    @State private var reminderFrame: CGRect = .zero
    @State private var sheetHeight: CGFloat = 0

    private enum Field: Hashable {
        case title, note, step(UUID), newStep
    }

    /// One of the to-do's photos while the sheet is open.
    private struct SheetPhoto: Identifiable {
        let id = UUID()
        var thumbnail: Data?
        /// Full size, for a photo picked here. Saved photos read theirs only when needed.
        var full: Data?
        /// The saved photo it came from (for the 2nd to 6th), so it is kept as it is on Save.
        var saved: TaskPhoto?
        /// The to-do's own (first) saved photo.
        var isTaskPhoto = false
    }

    /// One of the to-do's steps while the sheet is open.
    private struct Step: Identifiable {
        let id = UUID()
        var text: String
        var isDone = false
    }

    /// A new to-do on `date`.
    init(date: Date, category: CategoryChoice = .builtIn(.personal), focus: TaskSheetFocus? = nil,
         onSaved: ((TaskItem) -> Void)? = nil) {
        self.init(existing: nil, draft: TaskDraft(day: date, choice: category), focus: focus, onSaved: onSaved)
    }

    /// A new to-do filled in from Voice Add (or anything else), for the person to check.
    init(draft: TaskDraft, focus: TaskSheetFocus? = nil, onSaved: ((TaskItem) -> Void)? = nil) {
        self.init(existing: nil, draft: draft, focus: focus, onSaved: onSaved)
    }

    /// An existing to-do.
    init(task: TaskItem, focus: TaskSheetFocus? = nil) {
        var draft = TaskDraft(day: task.date, choice: task.choice)
        draft.title = task.title
        draft.notes = task.notes
        draft.time = task.time
        draft.reminderEnabled = task.reminderEnabled
        draft.reminderDate = task.reminderDate
        draft.repeatOption = task.repeatOption
        self.init(existing: task, draft: draft, focus: focus, onSaved: nil)
    }

    private init(existing: TaskItem?, draft: TaskDraft, focus: TaskSheetFocus?, onSaved: ((TaskItem) -> Void)?) {
        task = existing
        self.focus = focus
        self.onSaved = onSaved
        let nextHour = Self.nextHour(on: draft.day)
        _title = State(initialValue: draft.title)
        _notes = State(initialValue: draft.notes)
        _category = State(initialValue: draft.choice)
        _date = State(initialValue: draft.day)
        _hasTime = State(initialValue: draft.time != nil)
        _time = State(initialValue: draft.time ?? nextHour)
        _reminderEnabled = State(initialValue: draft.reminderEnabled)
        _reminderDate = State(initialValue: draft.reminderDate ?? draft.time ?? nextHour)
        _repeatOption = State(initialValue: draft.repeatOption)
        _steps = State(initialValue: (existing?.steps ?? []).enumerated().map { index, text in
            Step(text: text, isDone: existing.map { $0.stepsDone.indices.contains(index) && $0.stepsDone[index] } ?? false)
        })
        var photos: [SheetPhoto] = []
        if let existing {
            if existing.photoThumbnail != nil || existing.photoData != nil {
                photos.append(SheetPhoto(thumbnail: existing.photoThumbnail, isTaskPhoto: true))
            }
            photos += existing.sortedMorePhotos.map {
                SheetPhoto(thumbnail: $0.thumbnailData, saved: $0)
            }
        }
        if let picked = draft.photo {
            photos.append(SheetPhoto(thumbnail: picked.thumbnail, full: picked.photo))
        }
        _photos = State(initialValue: photos)
        _photosChanged = State(initialValue: draft.photo != nil)
        _expanded = State(initialValue: focus == .title ? nil : focus)
        _detent = State(initialValue: .large)
    }

    /// The next full hour on `day` (or today's next hour when `day` is today).
    static func nextHour(on day: Date) -> Date {
        let now = Date()
        let base = day.isToday ? now : day.atTime(of: now)
        return Calendar.current.nextDate(after: base, matching: DateComponents(minute: 0),
                                         matchingPolicy: .nextTime) ?? base
    }

    /// In photo mode (the Photo button) the photo comes first.
    private var photoFirst: Bool { task == nil && focus == .photo }

    // The body is split into small steps so the compiler can type-check each one quickly.
    var body: some View {
        withDialogs
            .proOffer($proOffer)
            // Task Details opens at full height, just under the top; a swipe down closes it.
            .presentationDetents(task == nil ? [.medium, .large] : [.large], selection: $detent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(32)
            .presentationBackground(Self.background)
            .task { await focusTitleIfNeeded() }
            .task { await showReminderTipIfNew() }
    }

    private static let background = LinearGradient(
        colors: [Color(hex: 0xFFF5FA), Color(hex: 0xF7F0FF)], startPoint: .top, endPoint: .bottom
    )

    /// The scrolling form with the save button pinned to the bottom.
    private var form: some View {
        ScrollViewReader { scroller in
            ScrollView {
                formContent
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                saveBar
            }
            .task {
                await scrollToFocus(with: scroller)
            }
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { height in
            sheetHeight = height
        }
    }

    /// The sheet's own space, where the Reminder row is measured.
    private static let space = "taskSheet"

    private var formContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if photoFirst {
                photoSection
            }
            titleField
            stepsSection
            if task == nil {
                categorySection
            }
            options
            if task != nil {
                deleteButton
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    /// Keeps the reminder and the title hint in step, and loads a picked photo.
    private var withChangeHandlers: some View {
        form
            .overlayPreferenceValue(ReminderRowAnchorKey.self) { anchor in
                reminderTip(anchor)
            }
            .onChange(of: detent) { _, newDetent in
                // Pulled down to half height, the cloud no longer fits under the row.
                if newDetent != .large, showsReminderTip { closeReminderTip() }
            }
            .onChange(of: reminderEnabled) { _, isOn in
                if isOn { askForNotifications() }
            }
            .onChange(of: time) { _, newTime in
                // Keep the reminder in step with the task time until the person turns it on.
                if !reminderEnabled { reminderDate = date.startOfDay.atTime(of: newTime) }
            }
            .onChange(of: title) { _, newTitle in
                hideTitleHint(for: newTitle)
            }
            .onChange(of: pickerItems) { _, items in
                loadPicked(items)
            }
    }

    /// The photo library, the camera and the full-size photo.
    private var withPhotoScreens: some View {
        withChangeHandlers
            .photosPicker(isPresented: $showsLibrary, selection: $pickerItems,
                          maxSelectionCount: max(TaskItem.maxPhotos - photos.count, 1),
                          selectionBehavior: .ordered, matching: .images)
            .fullScreenCover(isPresented: $showsCamera) {
                cameraScreen
            }
            .fullScreenCover(isPresented: $showsViewer) {
                PhotoViewer(images: photos.map { viewerImage($0) }, startAt: viewerIndex)
            }
    }

    private var cameraScreen: some View {
        CameraPicker { image in usePhoto(image) }
            .ignoresSafeArea()
    }

    private var withDialogs: some View {
        withPhotoScreens
            .alert("Notifications are off", isPresented: $showsNotificationAlert) {
                settingsButtons
            } message: {
                Text("Allow notifications for My Day in Settings to get reminders.")
            }
            .alert("Camera access is off", isPresented: $showsCameraAlert) {
                settingsButtons
            } message: {
                Text("Allow camera access for My Day in Settings, or choose a photo from your library.")
            }
            .alert("That photo couldn't be added", isPresented: $showsPhotoError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Please try another photo.")
            }
            .confirmationDialog("Delete this to-do?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteTask() }
            }
    }

    /// Once the sheet has slid up, the title takes the keyboard.
    private func focusTitleIfNeeded() async {
        let isNewTask = task == nil && !photoFirst && focus == nil
        if isNewTask || focus == .title {
            await Opening.settle()
            focusedField = .title
        }
    }

    /// Opens at the section asked for (Change date/time, Add reminder, Repeat).
    private func scrollToFocus(with scroller: ScrollViewProxy) async {
        guard let focus, focus != .title, focus != .photo else { return }
        try? await Task.sleep(for: .milliseconds(300))
        withAnimation { scroller.scrollTo(focus, anchor: .center) }
    }

    // MARK: Reminder tip

    /// The first time a to-do's details open (one without a reminder), the sheet rises to full
    /// height, as in the design, and a tip points at Reminder. It waits for another to-do when
    /// something else is going on, or when the cloud would not fit under the row.
    private func showReminderTipIfNew() async {
        guard task != nil, focus == nil, canShowReminderTip else { return }
        try? await Task.sleep(for: TipPacer.settle)
        guard !Task.isCancelled, canShowReminderTip, TipPacer.mayShow() else { return }
        if detent != .large {
            withAnimation(.snappy) { detent = .large }
            try? await Task.sleep(for: .seconds(0.6))
        }
        guard !Task.isCancelled, canShowReminderTip,
              ReminderTip.fits(rowFrame: reminderFrame, height: sheetHeight)
        else { return }
        didShowReminderTip = true
        TipPacer.shown()
        withAnimation(.easeOut(duration: 0.3)) { showsReminderTip = true }
    }

    /// Nothing else is going on: no keyboard, open panel, photo screen or question.
    private var canShowReminderTip: Bool {
        !didShowReminderTip && !showsReminderTip && !reminderEnabled && focusedField == nil && expanded == nil
            && !showsLibrary && !showsCamera && !showsViewer && !confirmDelete
    }

    @ViewBuilder
    private func reminderTip(_ anchor: Anchor<CGRect>?) -> some View {
        if showsReminderTip, let anchor {
            GeometryReader { proxy in
                ReminderTip(rowFrame: proxy[anchor], size: proxy.size,
                            onTry: openReminderFromTip, onDismiss: closeReminderTip)
            }
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }

    private func closeReminderTip() {
        withAnimation(.easeOut(duration: 0.25)) { showsReminderTip = false }
        Haptics.tap()
    }

    /// The glowing row was tapped: the tip goes and the reminder opens.
    private func openReminderFromTip() {
        withAnimation(.easeOut(duration: 0.25)) { showsReminderTip = false }
        toggle(.reminder)
    }

    private func hideTitleHint(for newTitle: String) {
        guard showsTitleHint, !newTitle.trimmed.isEmpty else { return }
        withAnimation { showsTitleHint = false }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task == nil ? "New Task ✨" : "Task Details")
                    .font(.rounded(.title2, weight: .heavy))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(task == nil ? "What would you like to do?" : "Change anything you like 💕")
                    .font(.rounded(.subheadline, weight: .medium))
                    .foregroundStyle(Palette.inkSoft)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.inkSoft)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Close")
        }
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                SheetLabel(text: "Task")
                Spacer(minLength: 8)
                // A to-do already has its category: just that one, beside it (tap to change).
                if task != nil {
                    CategoryMenuChip(selection: $category)
                }
            }
            TextField("", text: $title)
                .font(.rounded(.title3, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .submitLabel(.done)
                .focused($focusedField, equals: .title)
                .onSubmit { focusedField = nil }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(titleBorder, lineWidth: 1.5)
                )
                .accessibilityLabel("Task name")
            if showsTitleHint {
                Text("Please give your task a name 💕")
                    .font(.rounded(.caption, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xD7263D))
                    .transition(.opacity)
            }
        }
    }

    private var titleBorder: Color {
        if showsTitleHint { return Color(hex: 0xD7263D) }
        return focusedField == .title ? Palette.hotPink.opacity(0.6) : Palette.bubblegum.opacity(0.25)
    }

    // MARK: Steps

    /// The to-do's steps (tick, rewrite or remove each), then ＋ Add Step.
    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !steps.isEmpty {
                SheetLabel(text: "Steps · \(steps.filter(\.isDone).count) of \(steps.count)")
                ForEach($steps) { $step in
                    stepRow($step)
                }
            }
            if isAddingStep {
                newStepField
            }
            addStepButton
        }
        .animation(.snappy, value: steps.count)
        .animation(.snappy, value: isAddingStep)
    }

    private func stepRow(_ step: Binding<Step>) -> some View {
        let id = step.wrappedValue.id
        let isDone = step.wrappedValue.isDone
        return HStack(spacing: 6) {
            Button {
                step.wrappedValue.isDone.toggle()
                if step.wrappedValue.isDone {
                    CompletionFeedback.completed(finishingAll: steps.allSatisfy(\.isDone))
                } else {
                    Haptics.tap()
                }
            } label: {
                CheckBubble(isOn: isDone, tint: Palette.hotPink, size: 22)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(step.wrappedValue.text)
            .accessibilityValue(isDone ? "Done" : "Not done")
            TextField("Step", text: step.text, axis: .vertical)
                .font(.rounded(.body, weight: .semibold))
                .foregroundStyle(isDone ? Palette.inkSoft.opacity(0.75) : Palette.ink)
                .strikethrough(isDone, color: Palette.hotPink.opacity(0.6))
                .focused($focusedField, equals: .step(id))
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
            Button {
                withAnimation(.snappy) { steps.removeAll { $0.id == id } }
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
                .focused($focusedField, equals: .newStep)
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

    /// ＋ Add Step, in pink, like the line under a to-do's name in other to-do apps.
    private var addStepButton: some View {
        Button {
            if isAddingStep {
                addStep()
            } else {
                isAddingStep = true
            }
            focusedField = .newStep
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

    private func addStep() {
        let clean = newStep.trimmed
        guard !clean.isEmpty else {
            isAddingStep = false
            focusedField = nil
            return
        }
        steps.append(Step(text: clean))
        newStep = ""
        focusedField = .newStep
    }

    /// The steps as saved: blank ones left out, and one still being typed kept.
    private var cleanSteps: [Step] {
        var all = steps
        if !newStep.trimmed.isEmpty { all.append(Step(text: newStep.trimmed)) }
        return all.compactMap { step in
            let text = step.text.trimmed
            return text.isEmpty ? nil : Step(text: text, isDone: step.isDone)
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SheetLabel(text: "Category")
            CategoryPicker(selection: $category)
        }
    }

    private var options: some View {
        VStack(spacing: 10) {
            whenRow
            reminderRow
            repeatRow
            if !photoFirst {
                photoRow
            }
            noteRow
        }
    }

    private var whenRow: some View {
        OptionRow(emoji: "📅", title: "Date & Time", value: whenSummary, isExpanded: expanded == .when) {
            toggle(.when)
        } panel: {
            whenPanel
        }
        .id(TaskSheetFocus.when)
    }

    private var reminderRow: some View {
        OptionRow(emoji: "🔔", title: "Reminder", value: reminderSummary, isExpanded: expanded == .reminder) {
            toggle(.reminder)
        } panel: {
            reminderPanel
        }
        .anchorPreference(key: ReminderRowAnchorKey.self, value: .bounds) { $0 }
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named(Self.space))
        } action: { frame in
            reminderFrame = frame
        }
        .id(TaskSheetFocus.reminder)
    }

    private var repeatRow: some View {
        OptionRow(emoji: "🔁", title: "Repeat", value: repeatOption.label, isExpanded: expanded == .repeatRule) {
            toggle(.repeatRule)
        } panel: {
            repeatPanel
        }
        .id(TaskSheetFocus.repeatRule)
    }

    /// Photo. For a free account it opens only to see or remove a photo added before; adding one
    /// offers My Day Pro.
    private var photoRow: some View {
        let locked = !pro.isActive && photos.isEmpty
        let value = locked ? "👑 My Day Pro"
            : photos.isEmpty ? "None" : photos.count == 1 ? "1 photo" : "\(photos.count) photos"
        return OptionRow(emoji: "📷", title: "Photos", value: value, thumbnail: thumbnailImage,
                         thumbnailCount: photos.count,
                         isExpanded: expanded == .photo) {
            if locked {
                proOffer = .taskPhotos
            } else {
                toggle(.photo)
            }
        } panel: {
            photoPanel
        }
        .id(TaskSheetFocus.photo)
    }

    private var noteRow: some View {
        let value = notes.trimmed.isEmpty ? "None" : notes.trimmed
        return OptionRow(emoji: "📝", title: "Note", value: value, isExpanded: expanded == .note) {
            toggle(.note)
        } panel: {
            noteField
        }
        .id(TaskSheetFocus.note)
    }

    private var noteField: some View {
        TextField("Add a little note…", text: $notes, axis: .vertical)
            .font(.rounded(.body))
            .lineLimit(2...6)
            .focused($focusedField, equals: .note)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
    }

    private var photoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SheetLabel(text: "Photos")
            photoPanel
        }
    }

    private var photoPanel: some View {
        TaskPhotoPanel(
            images: photos.map { $0.thumbnail.flatMap(UIImage.init(data:)) },
            isLoading: isLoadingPhoto,
            onTake: { addPhoto { takePhoto() } },
            onChoose: { addPhoto { showsLibrary = true } },
            onView: { index in
                viewerIndex = index
                showsViewer = true
            },
            onRemove: { index in removePhoto(at: index) }
        )
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            confirmDelete = true
        } label: {
            Label("Delete Task", systemImage: "trash")
                .font(.rounded(.subheadline, weight: .bold))
                .foregroundStyle(Color(hex: 0xD7263D))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(Color.white.opacity(0.7)))
        }
        .buttonStyle(PressScaleStyle())
        .padding(.top, 4)
    }

    private static let saveBarFade = LinearGradient(
        colors: [Color(hex: 0xF7F0FF).opacity(0), Color(hex: 0xF7F0FF)], startPoint: .top, endPoint: .center
    )

    private var saveBar: some View {
        Button(action: save) {
            Text(task == nil ? "Add Task ✨" : "Save Changes ✨")
        }
        .buttonStyle(PillButtonStyle())
        .opacity(title.trimmed.isEmpty ? 0.6 : 1)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Self.saveBarFade)
    }

    // MARK: Panels

    private var whenPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DayChip(title: "Today", isOn: date.isToday) { date = Date().startOfDay }
                DayChip(title: "Tomorrow", isOn: date.isSameDay(as: Date().adding(days: 1))) {
                    date = Date().adding(days: 1)
                }
                Spacer(minLength: 0)
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .labelsHidden()
            }
            Toggle(isOn: $hasTime.animation()) {
                Label("Add a time", systemImage: "clock.fill")
                    .font(.rounded(.subheadline, weight: .semibold))
            }
            .tint(Palette.hotPink)
            if hasTime {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    .font(.rounded(.subheadline, weight: .semibold))
            }
        }
    }

    private var reminderPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $reminderEnabled.animation()) {
                Label("Remind me", systemImage: "bell.fill")
                    .font(.rounded(.subheadline, weight: .semibold))
            }
            .tint(Palette.hotPink)
            if reminderEnabled {
                DatePicker("Alert", selection: $reminderDate, in: Date()...)
                    .font(.rounded(.subheadline, weight: .semibold))
                if hasTime, reminderDate != date.startOfDay.atTime(of: time) {
                    Button("Use the task time") {
                        reminderDate = date.startOfDay.atTime(of: time)
                    }
                    .font(.rounded(.caption, weight: .bold))
                }
            }
            Text("My Day sends a gentle notification at this time.")
                .font(.rounded(.caption))
                .foregroundStyle(Palette.inkSoft)
        }
    }

    private var repeatPanel: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
            ForEach(RepeatOption.allCases) { option in
                DayChip(title: option.label, isOn: repeatOption == option) {
                    repeatOption = option
                }
            }
        }
    }

    // MARK: Summaries

    private var whenSummary: String {
        let day: String
        if date.isToday {
            day = "Today"
        } else if date.isSameDay(as: Date().adding(days: 1)) {
            day = "Tomorrow"
        } else {
            day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        guard hasTime else { return day }
        return day + " · " + time.formatted(date: .omitted, time: .shortened)
    }

    private var reminderSummary: String {
        guard reminderEnabled else { return "Off" }
        if reminderDate.isSameDay(as: date) {
            return reminderDate.formatted(date: .omitted, time: .shortened)
        }
        return reminderDate.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    /// The first photo, small, on the Photos row.
    private var thumbnailImage: UIImage? {
        photos.first?.thumbnail.flatMap(UIImage.init(data:))
    }

    /// A photo's full-size data, picked here or saved.
    private func fullData(_ photo: SheetPhoto) -> Data? {
        photo.full ?? photo.saved?.imageData ?? (photo.isTaskPhoto ? task?.photoData : nil)
    }

    private func viewerImage(_ photo: SheetPhoto) -> UIImage? {
        (fullData(photo) ?? photo.thumbnail).flatMap(UIImage.init(data:))
    }

    // MARK: Actions

    private func toggle(_ section: TaskSheetFocus) {
        Haptics.tap()
        focusedField = nil
        withAnimation(.snappy) {
            expanded = expanded == section ? nil : section
        }
    }

    @ViewBuilder
    private var settingsButtons: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        Button("Not Now", role: .cancel) {}
    }

    /// Asks for notification permission the first time a reminder is switched on.
    private func askForNotifications() {
        Task {
            if !(await ReminderCenter.requestPermission()) {
                reminderEnabled = false
                showsNotificationAlert = true
            }
        }
    }

    /// Taking, choosing or replacing a photo: with My Day Pro.
    private func addPhoto(_ action: () -> Void) {
        if pro.isActive {
            action()
        } else {
            proOffer = .taskPhotos
        }
    }

    private func takePhoto() {
        Task {
            if await CameraAccess.request() {
                showsCamera = true
            } else {
                showsCameraAlert = true
            }
        }
    }

    /// The photos chosen in the library, in the order they were picked.
    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        isLoadingPhoto = true
        Task {
            var prepared: [PhotoProcessor.Output?] = []
            for item in items {
                let raw = try? await item.loadTransferable(type: Data.self)
                prepared.append(await Task.detached(priority: .userInitiated) {
                    raw.flatMap(PhotoProcessor.prepare)
                }.value)
            }
            finishPhotos(prepared)
            pickerItems = []
        }
    }

    private func usePhoto(_ image: UIImage) {
        isLoadingPhoto = true
        let raw = image.jpegData(compressionQuality: 0.92)
        Task {
            let prepared = await Task.detached(priority: .userInitiated) {
                raw.flatMap(PhotoProcessor.prepare)
            }.value
            finishPhotos([prepared])
        }
    }

    /// Adds the photos that could be read, up to the most a to-do can have.
    private func finishPhotos(_ prepared: [PhotoProcessor.Output?]) {
        isLoadingPhoto = false
        let added = prepared.compactMap { $0 }
            .prefix(max(TaskItem.maxPhotos - photos.count, 0))
            .map { SheetPhoto(thumbnail: $0.thumbnail, full: $0.photo) }
        if prepared.contains(where: { $0 == nil }) {
            showsPhotoError = true
        }
        guard !added.isEmpty else { return }
        withAnimation(.snappy) {
            photos += added
            photosChanged = true
        }
        Haptics.tap()
    }

    private func removePhoto(at index: Int) {
        guard photos.indices.contains(index) else { return }
        withAnimation(.snappy) {
            photos.remove(at: index)
            photosChanged = true
        }
    }

    /// The first photo goes in the to-do's own photo; the others are its `morePhotos`. Saved
    /// photos that stay are kept as they are (only their order changes), so iCloud doesn't upload
    /// them again.
    private func savePhotos(to saved: TaskItem) {
        if let first = photos.first {
            // The to-do's own photo stays as it is; any other photo that is now first moves in.
            if !first.isTaskPhoto {
                saved.photoData = fullData(first)
                saved.photoThumbnail = first.thumbnail
            }
        } else {
            saved.photoData = nil
            saved.photoThumbnail = nil
        }
        let rest = Array(photos.dropFirst())
        let kept = Set(rest.compactMap { $0.saved?.persistentModelID })
        for old in saved.morePhotos ?? [] where !kept.contains(old.persistentModelID) {
            context.delete(old)
        }
        var more: [TaskPhoto] = []
        for (order, photo) in rest.enumerated() {
            if let existing = photo.saved {
                existing.order = order
                more.append(existing)
            } else if let full = fullData(photo) {
                let added = TaskPhoto(imageData: full, thumbnailData: photo.thumbnail, order: order)
                context.insert(added)
                more.append(added)
            }
        }
        saved.morePhotos = more
    }

    private func save() {
        let cleanTitle = title.trimmed
        guard !cleanTitle.isEmpty else {
            withAnimation { showsTitleHint = true }
            focusedField = .title
            Haptics.tap()
            return
        }
        let day = date.startOfDay
        let taskTime = hasTime ? day.atTime(of: time) : nil

        let saved: TaskItem
        if let task {
            task.title = cleanTitle
            task.notes = notes.trimmed
            task.choice = category
            task.date = day
            task.time = taskTime
            task.reminderEnabled = reminderEnabled
            task.reminderDate = reminderEnabled ? reminderDate : nil
            task.repeatOption = repeatOption
            saved = task
        } else {
            saved = TaskItem(title: cleanTitle, notes: notes.trimmed, date: day,
                             time: taskTime, reminderEnabled: reminderEnabled, reminderDate: reminderDate,
                             repeatOption: repeatOption)
            context.insert(saved)
            saved.choice = category
        }
        let finalSteps = cleanSteps
        saved.steps = finalSteps.map(\.text)
        saved.stepsDone = finalSteps.map(\.isDone)
        if photosChanged {
            savePhotos(to: saved)
        }

        ReminderCenter.sync(saved)
        if saved.activeReminder != nil {
            // A reminder that came from Voice Add has not asked for permission yet.
            Task {
                if await ReminderCenter.requestPermission() { ReminderCenter.sync(saved) }
            }
        }
        Haptics.success()
        onSaved?(saved)
        dismiss()
    }

    private func deleteTask() {
        guard let task else { return }
        dismiss()
        // Delete after the sheet has gone, so no view reads the removed model.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            TaskActions.delete(task, in: context)
        }
    }
}

// MARK: - Pieces

/// Small caps label above a section of the task and category sheets.
struct SheetLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.rounded(.footnote, weight: .heavy))
            .foregroundStyle(Palette.berry.opacity(0.8))
            .textCase(.uppercase)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row that opens a small panel: "📅 Date & Time · Today ⌄".
struct OptionRow<Panel: View>: View {
    let emoji: String
    let title: String
    let value: String
    var thumbnail: UIImage?
    /// With more than one photo, a little count on the thumbnail.
    var thumbnailCount = 1
    let isExpanded: Bool
    let toggle: () -> Void
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    EmojiArt(emoji: emoji, size: 19)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.rounded(.subheadline, weight: .bold))
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                if thumbnailCount > 1 {
                                    Text("\(thumbnailCount)")
                                        .font(.rounded(.caption2, weight: .heavy))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 5)
                                        .frame(minWidth: 18, minHeight: 18)
                                        .background(Capsule().fill(Palette.hotPink))
                                        .overlay(Capsule().strokeBorder(Color.white, lineWidth: 1.5))
                                        .offset(x: 6, y: 6)
                                }
                            }
                            .accessibilityHidden(true)
                    } else {
                        Text(crowned: value)
                            .font(.rounded(.subheadline, weight: .medium))
                            .foregroundStyle(Palette.inkSoft)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.inkSoft)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityHint(isExpanded ? "Hides the options" : "Shows the options")
            .accessibilityAddTraits(.isButton)

            if isExpanded {
                panel()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white, lineWidth: 1.2)
        )
    }
}

/// Small pill for quick choices (Today, Tomorrow, repeat options).
struct DayChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.snappy) { action() }
        } label: {
            Text(title)
                .font(.rounded(.subheadline, weight: .bold))
                .foregroundStyle(isOn ? Color.white : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(isOn ? AnyShapeStyle(Palette.hotPink.gradient)
                                               : AnyShapeStyle(Color(hex: 0xFFF1F7))))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityAddTraits(isOn ? AccessibilityTraits.isSelected : [])
    }
}

/// Personal · Work · Health · Learning · Shopping, then the categories the person added.
struct CategoryPicker: View {
    @Binding var selection: CategoryChoice
    /// Templates use only the five built-in categories.
    var includesCustom = true
    @Query(sort: \CustomCategory.createdAt) private var customs: [CustomCategory]
    @AppStorage(Prefs.hiddenCategories) private var hiddenCategories = ""
    @AppStorage(Prefs.categoryOrder) private var categoryOrder = ""

    private var choices: [CategoryChoice] {
        let all = CategoryOrder.arrange(customs: customs, hidden: hiddenCategories, order: categoryOrder)
        guard !includesCustom else { return all }
        return all.filter { if case .builtIn = $0 { true } else { false } }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
            ForEach(choices, id: \.key) { choice in
                option(choice)
            }
        }
    }

    private func option(_ choice: CategoryChoice) -> some View {
        let isOn = selection == choice
        return Button {
            withAnimation(.snappy) { selection = choice }
            Haptics.tap()
        } label: {
            HStack(spacing: 4) {
                CategoryIcon(choice: choice, size: 22)
                Text(choice.label)
                    .foregroundStyle(isOn ? Color.white : choice.textColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.rounded(.footnote, weight: .bold))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background {
                ZStack {
                    Capsule().fill(Color.white)
                    Capsule().fill(isOn ? AnyShapeStyle(choice.color.gradient)
                                        : AnyShapeStyle(choice.color.opacity(0.14)))
                }
            }
            .overlay(Capsule().strokeBorder(choice.color.opacity(isOn ? 0 : 0.4), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(isOn ? AccessibilityTraits.isSelected : [])
    }
}

extension CategoryPicker {
    /// Only the five built-in categories (for templates).
    init(builtIn selection: Binding<TaskCategory>) {
        self.init(
            selection: Binding(
                get: { CategoryChoice.builtIn(selection.wrappedValue) },
                set: { choice in
                    if case .builtIn(let category) = choice {
                        selection.wrappedValue = category
                    }
                }
            ),
            includesCustom: false
        )
    }
}

/// A to-do's category as one chip (in Task Details, beside the task's name). Tapping it lists
/// the categories, for the rare change.
struct CategoryMenuChip: View {
    @Binding var selection: CategoryChoice
    @Query(sort: \CustomCategory.createdAt) private var customs: [CustomCategory]
    @AppStorage(Prefs.hiddenCategories) private var hiddenCategories = ""
    @AppStorage(Prefs.categoryOrder) private var categoryOrder = ""

    private var choices: [CategoryChoice] {
        CategoryOrder.arrange(customs: customs, hidden: hiddenCategories, order: categoryOrder)
    }

    var body: some View {
        Menu {
            Picker("Category", selection: $selection) {
                ForEach(choices, id: \.key) { choice in
                    Text("\(choice.emoji) \(choice.label)").tag(choice)
                }
            }
        } label: {
            HStack(spacing: 5) {
                CategoryIcon(choice: selection, size: 22)
                Text(selection.label)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .heavy))
            }
            .font(.rounded(.footnote, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(Capsule().fill(selection.color.gradient))
            .shadow(color: selection.color.opacity(0.3), radius: 4, x: 0, y: 2)
            .contentShape(Capsule())
        }
        .accessibilityLabel("Category: \(selection.label)")
        .accessibilityHint("Changes the category")
    }
}
