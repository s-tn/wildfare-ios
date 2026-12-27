import SwiftUI

/// What the group editor starts from: a saved group to change, or airports for a new one.
struct GroupDraft: Identifiable {
    let id = UUID()
    var existing: AirportGroup?
    var name = ""
    var codes: [String] = []

    static func new(codes: [String] = []) -> GroupDraft {
        GroupDraft(codes: Array(GroupStore.airports(in: codes).prefix(SearchQuery.maxAirportsPerSide)))
    }

    static func editing(_ group: AirportGroup) -> GroupDraft {
        GroupDraft(existing: group, name: group.name, codes: group.codes)
    }
}

/// Makes or changes one of the user's own airport groups: a name and two to four airports.
struct GroupEditorView: View {
    let draft: GroupDraft
    /// Called with the saved group, or nil when the group was deleted.
    let onFinish: (AirportGroup?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var codes: [String]
    @State private var text = ""
    @State private var confirmingDelete = false
    @FocusState private var nameFocused: Bool
    @FocusState private var searchFocused: Bool

    init(draft: GroupDraft, onFinish: @escaping (AirportGroup?) -> Void = { _ in }) {
        self.draft = draft
        self.onFinish = onFinish
        _name = State(initialValue: draft.name)
        _codes = State(initialValue: draft.codes)
    }

    private var store: GroupStore { GroupStore.shared }
    private var limit: Int { SearchQuery.maxAirportsPerSide }
    private var full: Bool { codes.count >= limit }
    private var label: String { GroupStore.label(name) }
    private var nameTaken: Bool { !label.isEmpty && store.nameTaken(label, except: draft.existing?.id) }

    /// Another group that already holds exactly these airports.
    private var twin: AirportGroup? {
        store.all.first { $0.id != draft.existing?.id && $0.matches(codes) }
    }

    private var canSave: Bool {
        !label.isEmpty && !nameTaken && GroupStore.canSave(codes)
    }

    /// A valid three-letter code that isn't in the bundled list can still join a group.
    private var customCode: String? {
        let code = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3,
              code.allSatisfy({ $0.isASCII && $0.isLetter }),
              Airports.airport(code) == nil else { return nil }
        return code
    }

    var body: some View {
        NavigationStack {
            SkyList {
                Section {
                    TextField("Group name", text: $name)
                        .textInputAutocapitalization(.words)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onChange(of: name) { _, value in
                            if value.count > GroupStore.maxNameLength {
                                name = String(value.prefix(GroupStore.maxNameLength))
                            }
                        }
                } header: {
                    Text("Name").capsLabel()
                } footer: {
                    if nameTaken {
                        Text("You already have a group called \(label).")
                            .foregroundStyle(Theme.warning)
                    }
                }

                Section {
                    if codes.isEmpty {
                        Text("No airports yet. Add at least two below.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(codes, id: \.self) { code in
                        HStack(spacing: 12) {
                            Text(code)
                                .font(.headline.monospaced())
                                .frame(width: 52, alignment: .leading)
                            Text(Airports.city(code))
                            Spacer()
                            Button {
                                codes.removeAll { $0 == code }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(Theme.warning)
                            }
                            .buttonStyle(.press)
                            .accessibilityLabel("Remove \(Airports.city(code))")
                        }
                    }
                    .onMove { codes.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("In this group · \(codes.count) of \(limit)").capsLabel()
                } footer: {
                    if let twin {
                        Text("\(twin.name) already has exactly these airports.")
                    } else if codes.count == 1 {
                        Text("Add one more airport to make a group.")
                    }
                }

                Section {
                    // A plain field, not the navigation bar's search: that one hides Save while it is in use.
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("City or airport code", text: $text)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                            .focused($searchFocused)
                            .submitLabel(.done)
                        if !text.isEmpty {
                            Button {
                                text = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.press)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    if let customCode {
                        Button {
                            toggle(customCode)
                        } label: {
                            Label("Use airport code \(customCode)", systemImage: "airplane")
                        }
                        .disabled(full && !codes.contains(customCode))
                    }
                    ForEach(Airports.matching(text)) { airport in
                        Button {
                            toggle(airport.code)
                        } label: {
                            HStack(spacing: 12) {
                                Text(airport.code)
                                    .font(.headline.monospaced())
                                    .frame(width: 52, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(airport.city)
                                    Text(airport.region)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if codes.contains(airport.code) {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.regular))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .disabled(full && !codes.contains(airport.code))
                    }
                } header: {
                    Text(full ? "Group is full" : "Add airports").capsLabel()
                }

                if draft.existing != nil {
                    Section {
                        Button("Delete group", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .themedList()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(draft.existing == nil ? "New group" : "Edit group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        .tint(Theme.accent)
                }
            }
            .confirmationDialog(
                "Delete \(draft.existing?.name ?? "this group")?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete group", role: .destructive, action: delete)
            } message: {
                Text("Saved searches and alerts that used these airports are not changed.")
            }
            .onAppear {
                if draft.existing == nil && name.isEmpty { nameFocused = true }
            }
        }
    }

    private func toggle(_ code: String) {
        if let index = codes.firstIndex(of: code) {
            codes.remove(at: index)
        } else if !full {
            codes.append(code)
        }
        text = ""
    }

    private func save() {
        let saved: AirportGroup?
        if let existing = draft.existing {
            saved = store.update(id: existing.id, name: name, codes: codes)
        } else {
            saved = store.create(name: name, codes: codes)
        }
        guard let saved else { return }
        onFinish(saved)
        dismiss()
    }

    private func delete() {
        guard let existing = draft.existing else { return }
        store.remove(existing)
        onFinish(nil)
        dismiss()
    }
}
