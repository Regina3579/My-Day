import SwiftUI

/// "Reorder Categories", from pressing and holding a category on the To-Dos screen: drag the
/// categories by their ≡ handles into the order the row at the top should show them, or tap a
/// red ⊖ to delete one. Done keeps the changes; Cancel drops them; Reset puts the order back
/// to My Day's own.
struct ReorderCategoriesSheet: View {
    /// Called on Done with the new order and the categories the person deleted.
    let onSave: (_ order: [CategoryChoice], _ deleted: [CategoryChoice]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [CategoryChoice]
    @State private var deleted: [CategoryChoice] = []
    @State private var pendingDelete: CategoryChoice?
    /// The order before any reordering, for Reset.
    private let standard: [CategoryChoice]

    init(categories: [CategoryChoice], standard: [CategoryChoice],
         onSave: @escaping (_ order: [CategoryChoice], _ deleted: [CategoryChoice]) -> Void) {
        _rows = State(initialValue: categories)
        self.standard = standard
        self.onSave = onSave
    }

    /// My Day's own order, without the categories deleted here.
    private var standardLeft: [CategoryChoice] {
        let gone = Set(deleted.map(\.key))
        return standard.filter { !gone.contains($0.key) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows, id: \.key) { choice in
                        HStack(spacing: 12) {
                            CategoryIcon(choice: choice, size: 28)
                                .accessibilityHidden(true)
                            Text(choice.label)
                                .font(.rounded(.body, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                        }
                        .padding(.vertical, 2)
                        // Personal stays: deleted categories' to-dos move there.
                        .deleteDisabled(!Self.canDelete(choice))
                    }
                    .onMove { source, destination in
                        rows.move(fromOffsets: source, toOffset: destination)
                        Haptics.tap()
                    }
                    .onDelete { offsets in
                        guard let index = offsets.first, rows.indices.contains(index) else { return }
                        pendingDelete = rows[index]
                    }
                } footer: {
                    Text("Drag a category by its ≡ handle to move it. The first one comes right after All. Tap the red ⊖ to delete a category; its to-dos move to Personal.")
                }

                Section {
                    Button("Reset to My Day's Order") {
                        withAnimation(.snappy) { rows = standardLeft }
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(rows.map(\.key) == standardLeft.map(\.key))
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(rows, deleted)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .confirmationDialog("Delete “\(pendingDelete?.label ?? "")”?", isPresented: deleteBinding,
                                titleVisibility: .visible, presenting: pendingDelete) { choice in
                Button("Delete “\(choice.label)”", role: .destructive) {
                    withAnimation(.snappy) {
                        rows.removeAll { $0.key == choice.key }
                        deleted.append(choice)
                    }
                    Haptics.tap()
                }
            } message: { _ in
                Text("Its to-dos stay, in Personal. Tap Done to keep this.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(hex: 0xFFF5F9))
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    static func canDelete(_ choice: CategoryChoice) -> Bool {
        if case .builtIn(let builtIn) = choice { return builtIn.canDelete }
        return true
    }
}
