import SwiftUI

/// SwiftUI gives the insertion gap before removal. Persistence expects the final index.
func listDestination(from source: IndexSet, to gap: Int, count: Int) -> (from: Int, to: Int)? {
    guard source.count == 1, let from = source.first, (0..<count).contains(from),
          (0...count).contains(gap) else { return nil }
    let to = gap > from ? gap - 1 : gap
    return from == to ? nil : (from, to)
}

private struct ListWrite: Identifiable {
    let id = UUID()
    let perform: @MainActor () async throws -> Void
}

private struct ListWriter: ViewModifier {
    @Binding var pending: ListWrite?
    @State private var error: LocalizedStringKey?

    func body(content: Content) -> some View {
        content
            .disabled(pending != nil)
            .interactiveDismissDisabled(pending != nil)
            .task(id: pending?.id) {
                guard let operation = pending else { return }
                defer { pending = nil }
                do {
                    try Task.checkCancellation()
                    try await operation.perform()
                } catch is CancellationError {
                    return
                } catch CustomListError.limitExceeded {
                    error = "You’ve reached the limit for lists or titles."
                } catch CustomListError.alreadyPresent {
                    error = "Already in this list"
                } catch PersistenceError.staleRevision, PersistenceError.staleGeneration,
                        CustomListError.listNotFound, CustomListError.itemNotFound {
                    error = "The list changed. Check the latest order and try again."
                } catch {
                    self.error = "Couldn’t save your changes. Try again."
                }
            }
            .alert("My Lists", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                if let error { Text(error) }
            }
    }
}

// Keep the native edit control in the scrolling content so its text can scale.
private struct ListOrderHeader: View {
    var body: some View {
        HStack {
            Text("Manual order")
            Spacer()
            EditButton().font(.body).accessibilityIdentifier("lists.edit")
        }
        .textCase(nil)
    }
}

private struct MoveCommands: View {
    let index: Int
    let count: Int
    let move: (Int) -> Void

    var body: some View {
        if index > 0 {
            Button { move(index - 1) } label: { Label("Move up", systemImage: "arrow.up") }
                .accessibilityIdentifier("lists.move_up")
        }
        if index + 1 < count {
            Button { move(index + 1) } label: { Label("Move down", systemImage: "arrow.down") }
                .accessibilityIdentifier("lists.move_down")
        }
    }
}

private struct NameRequest: Identifiable {
    let id = UUID()
    let list: ListSummary?
    let fence: WriteFence
}

private struct ListNameEditor: View {
    let request: NameRequest
    let store: PersonalTrackingStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var conflict: FencedValue<CustomListName?>?
    @State private var pending: ListWrite?
    @FocusState private var focused: Bool

    init(request: NameRequest, store: PersonalTrackingStore) {
        self.request = request
        self.store = store
        _name = State(initialValue: request.list?.name.text.string ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("List name", text: $name)
                        .focused($focused)
                        .accessibilityIdentifier("lists.name")
                        .submitLabel(.done)
                        .onSubmit(save)
                } footer: {
                    if name.utf16.count > 120 {
                        Text("Shorten the name. Some symbols count twice.").foregroundStyle(.red)
                    } else if !name.isEmpty && CustomListName(name) == nil {
                        Text("Enter a name with visible text and no control characters.").foregroundStyle(.red)
                    }
                    Text("\(name.utf16.count) of 120")
                }
            }
            .navigationTitle(request.list == nil ? Text("New list") : Text("Rename list"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(CustomListName(name) == nil)
                        .accessibilityIdentifier("lists.save")
                }
            }
            .onAppear { focused = true }
        }
        .modifier(ListWriter(pending: $pending))
        .alert("Rename list", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
               presenting: conflict) { current in
            Button("Rename list") {
                guard let list = request.list, let valid = CustomListName(name) else { return }
                pending = ListWrite {
                    try await store.renameList(list.id, name: valid, expecting: current.fence)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { current in
            Text("The list is now called “\(current.value?.text.string ?? "")”. Replace this name?")
        }
    }

    private func save() {
        guard pending == nil, let valid = CustomListName(name) else { return }
        pending = ListWrite {
            let current = try await store.listNameForEdit(request.list?.id, generation: request.fence.generation)
            if let list = request.list {
                guard current.value == list.name else {
                    conflict = current
                    return
                }
                try await store.renameList(list.id, name: valid, expecting: current.fence)
            } else {
                _ = try await store.createList(name: valid, expecting: current.fence)
            }
            dismiss()
        }
    }
}

/// Layout is derived from the current title order. No image is stored on the list.
struct ListCover: View {
    @Environment(\.palette) private var palette
    let posters: [ListSummary.Poster]
    let width: CGFloat

    var body: some View {
        Group {
            if posters.count == 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        poster(posters[0], width: width / 2)
                        poster(posters[1], width: width / 2)
                    }
                    HStack(spacing: 0) {
                        poster(posters[2], width: width / 2)
                        poster(posters[3], width: width / 2)
                    }
                }
            } else if let first = posters.first {
                poster(first, width: width)
            } else {
                palette.surfaceContainer
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: min(12, width / 8)))
        .accessibilityHidden(true)
    }

    private func poster(_ item: ListSummary.Poster, width: CGFloat) -> some View {
        MediaPosterView(kind: item.kind, title: item.title.string, posterURL: item.url,
                        width: width, cornerRadius: 0)
    }
}

/// The watched share of a list. The bar repeats the number, so only the text is spoken.
struct ListProgressLine: View {
    let percent: Int

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(percent), total: 100)
                .tint(BingeeStyle.accent)
                .accessibilityHidden(true)
            Text(Double(percent) / 100, format: .percent.precision(.fractionLength(0)))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                // List headers already dim the hierarchical styles.
                .foregroundStyle(Color.secondary)
                .fixedSize()
                .accessibilityLabel(Text("\(percent)% completed"))
        }
    }
}

struct CustomListsView: View {
    let store: PersonalTrackingStore
    var title: MediaItem.PortableMetadata?
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: FencedValue<[ListSummary]>?
    @State private var editor: NameRequest?
    @State private var deletion: NameRequest?
    @State private var pending: ListWrite?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        Group {
            if failed {
                ListLoadFailure { retry += 1 }
            } else if let snapshot {
                if snapshot.value.isEmpty {
                    ContentUnavailableView {
                        Label("No lists yet", systemImage: "list.bullet")
                    } description: {
                        Text("Group movies and TV series without adding them to your collection.")
                    } actions: {
                        newList(snapshot.fence)
                    }
                } else {
                    rows(snapshot)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("My Lists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if title != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("lists.done")
                }
            }
            if let snapshot, !snapshot.value.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { newList(snapshot.fence) }
            }
        }
        .sheet(item: $editor) { ListNameEditor(request: $0, store: store) }
        .alert("Delete this list?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { request in
            Button("Delete", role: .destructive) {
                if let list = request.list {
                    pending = ListWrite { try await store.deleteList(list.id, expecting: request.fence) }
                }
            }.accessibilityIdentifier("lists.confirm_delete")
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("“\(request.list?.name.text.string ?? "")” will be deleted. Your collection and viewing history won’t change.")
        }
        .modifier(ListWriter(pending: $pending))
        .task(id: retry) {
            failed = false
            do {
                for try await next in store.observeLists(for: title?.aliases.primary) {
                    guard !Task.isCancelled else { return }
                    snapshot = next
                }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private func newList(_ fence: WriteFence) -> some View {
        Button { editor = NameRequest(list: nil, fence: fence) } label: {
            Label("New list", systemImage: "plus")
        }
        .accessibilityIdentifier("lists.new")
    }

    private func rows(_ state: FencedValue<[ListSummary]>) -> some View {
        List {
            if let title {
                Section {
                    ForEach(state.value) { list in
                        Button {
                            pending = ListWrite {
                                if let member = list.member {
                                    try await store.removeListItem(list.id, media: member, expecting: state.fence)
                                } else if list.titleStored {
                                    try await store.addListItem(list.id, reference: title.aliases.primary, expecting: state.fence)
                                } else {
                                    try await store.addListItem(list.id, metadata: title, expecting: state.fence)
                                }
                            }
                        } label: {
                            HStack {
                                summary(list)
                                Spacer()
                                Image(systemName: list.member == nil ? "plus.circle" : "checkmark.circle.fill")
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityAddTraits(list.member == nil ? [] : .isSelected)
                        .accessibilityHint(list.member == nil ? Text("Add to this list") : Text("Remove from this list"))
                        .accessibilityIdentifier("lists.choose")
                    }
                } header: {
                    Text(verbatim: title.title.string).textCase(nil)
                } footer: {
                    Text("Tap a list to add or remove this title. Changes are saved immediately.")
                }
            } else {
                Section {
                    ForEach(Array(state.value.enumerated()), id: \.element.id) { index, list in
                        HStack {
                            NavigationLink(value: ShellNavigation.Route.customList(list.id)) { summary(list) }
                                .accessibilityIdentifier("lists.open")
                            Menu {
                                Button { editor = NameRequest(list: list, fence: state.fence) } label: {
                                    Label("Rename list", systemImage: "pencil")
                                }.accessibilityIdentifier("lists.rename")
                                MoveCommands(index: index, count: state.value.count) { to in
                                    move(list.id, to: to, fence: state.fence)
                                }
                                Button(role: .destructive) { deletion = NameRequest(list: list, fence: state.fence) } label: {
                                    Label("Delete list", systemImage: "trash")
                                }.accessibilityIdentifier("lists.delete")
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Actions for \(list.name.text.string)")
                            .accessibilityIdentifier("lists.actions")
                        }
                    }
                    .onMove { offsets, gap in
                        if let target = listDestination(from: offsets, to: gap, count: state.value.count) {
                            move(state.value[target.from].id, to: target.to, fence: state.fence)
                        }
                    }
                } header: {
                    if state.value.count > 1 { ListOrderHeader() }
                }
            }
        }
    }

    private func summary(_ list: ListSummary) -> some View {
        HStack(spacing: 12) {
            ListCover(posters: list.cover, width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: list.name.text.string).font(.headline).foregroundStyle(.primary)
                Text("\(list.count) titles").font(.subheadline).foregroundStyle(.secondary)
                if let percent = list.percent { ListProgressLine(percent: percent) }
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func move(_ id: CustomListID, to: Int, fence: WriteFence) {
        pending = ListWrite { try await store.moveList(id, to: to, expecting: fence) }
    }
}

private struct ListLoadFailure: View {
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t load your lists", systemImage: "exclamationmark.triangle")
        } actions: { Button("Retry", action: retry) }
    }
}

struct CustomListDetailView: View {
    let store: PersonalTrackingStore
    let settingsStore: AppSettingsStore
    let id: CustomListID
    let search: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: FencedValue<ListContents?>?
    @State private var pending: ListWrite?
    @State private var failed = false
    @State private var retry = 0
    @State private var editMode: EditMode = .inactive
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isGrid: Bool { settingsStore.listDisplayMode == .grid }

    var body: some View {
        Group {
            if failed {
                ListLoadFailure { retry += 1 }
            } else if let snapshot, let contents = snapshot.value {
                if contents.items.isEmpty {
                    ContentUnavailableView {
                        Label("No titles yet", systemImage: "film.stack")
                    } description: {
                        Text("Open a movie or TV series and tap My Lists to add it here.")
                    } actions: {
                        Button("Go to Search", action: search)
                            .accessibilityIdentifier("lists.search")
                    }
                } else if isGrid {
                    grid(contents.items, percent: contents.percent, fence: snapshot.fence)
                } else {
                    rows(contents.items, percent: contents.percent, fence: snapshot.fence)
                        .environment(\.editMode, $editMode)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text(verbatim: snapshot?.value?.name.text.string ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let contents = snapshot?.value, !contents.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editMode = .inactive
                        settingsStore.listDisplayMode = isGrid ? .list : .grid
                    } label: {
                        Label(isGrid ? "Switch to list view" : "Switch to grid view",
                              systemImage: isGrid ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityIdentifier("lists.display_mode")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: search) { Label("Go to Search", systemImage: "magnifyingglass") }
                        .accessibilityIdentifier("lists.search")
                }
            }
        }
        .modifier(ListWriter(pending: $pending))
        .task(id: retry) {
            failed = false
            do {
                for try await next in store.observeList(id) {
                    guard !Task.isCancelled else { return }
                    guard let contents = next.value else { dismiss(); return }
                    if contents.items.count < 2 { editMode = .inactive }
                    snapshot = next
                }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private func rows(_ items: [ListContents.Item], percent: Int?, fence: WriteFence) -> some View {
        List {
            Section {
                ForEach(items) { item in
                    HStack {
                        NavigationLink(value: ShellNavigation.Route.title(item.reference, item.title.string)) {
                            HStack(spacing: 12) {
                                MediaPosterView(kind: item.reference.kind, title: item.title.string,
                                                posterURL: item.posterURL, width: 52, cornerRadius: 8)
                                titleText(item)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .accessibilityIdentifier("lists.title")
                        titleActions(item, count: items.count, fence: fence)
                    }
                }
                .onMove { offsets, gap in
                    if let target = listDestination(from: offsets, to: gap, count: items.count) {
                        move(items[target.from].id, to: target.to, fence: fence)
                    }
                }
            } header: {
                header(items.count, percent: percent)
            }
        }
    }

    private func grid(_ items: [ListContents.Item], percent: Int?, fence: WriteFence) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(items.count, percent: percent)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: CollectionDetailView.gridColumns(horizontalSizeClass: horizontalSizeClass,
                                                                    dynamicTypeSize: dynamicTypeSize), spacing: 14) {
                    ForEach(items) { item in
                        gridCard(item, count: items.count, fence: fence)
                    }
                }
            }
            .padding(BingeeStyle.gap)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
        .background(palette.canvas)
        .accessibilityIdentifier("lists.grid")
    }

    private func gridCard(_ item: ListContents.Item, count: Int, fence: WriteFence) -> some View {
        // The menu sits beside the title: over a poster its symbol can be unreadable.
        ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: ShellNavigation.Route.title(item.reference, item.title.string)) {
                VStack(alignment: .leading, spacing: 8) {
                    MediaPosterView(kind: item.reference.kind, title: item.title.string, posterURL: item.posterURL,
                                    width: dynamicTypeSize.isAccessibilitySize ? 110 : 128)
                        .frame(maxWidth: .infinity)
                    titleText(item)
                        .multilineTextAlignment(.leading)
                        .padding(.trailing, 36)
                        .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lists.title")

            titleActions(item, count: count, fence: fence)
                .padding(.trailing, -10)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bingeeCardSurface(cornerRadius: 18)
    }

    private func titleActions(_ item: ListContents.Item, count: Int, fence: WriteFence) -> some View {
        Menu {
            MoveCommands(index: item.position, count: count) { to in
                move(item.id, to: to, fence: fence)
            }
            Button(role: .destructive) {
                pending = ListWrite { try await store.removeListItem(id, media: item.id, expecting: fence) }
            } label: { Label("Remove from list", systemImage: "minus.circle") }
            .accessibilityIdentifier("lists.remove")
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Actions for \(item.title.string)")
        .accessibilityIdentifier("lists.title_actions")
    }

    private func titleText(_ item: ListContents.Item) -> some View {
        // Side by side, large text leaves too little width and breaks the words.
        let facts = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: item.title.string).font(.headline)
            facts {
                Text(item.reference.kind == .movie ? "Movie" : "TV Series")
                if let year = item.year { Text(verbatim: String(year)) }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func header(_ count: Int, percent: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(count) titles")
                Spacer()
                if count > 1, !isGrid {
                    Button {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    } label: {
                        if editMode.isEditing {
                            Text("Done")
                        } else {
                            Label("Reorder", systemImage: "arrow.up.arrow.down")
                        }
                    }
                    .font(.body)
                    .accessibilityIdentifier("lists.reorder")
                }
            }
            if let percent {
                ListProgressLine(percent: percent).accessibilityIdentifier("lists.progress")
            }
            if editMode.isEditing { Text("Drag titles to reorder them.") }
        }
        .textCase(nil)
    }

    private func move(_ media: MediaLocalID, to: Int, fence: WriteFence) {
        pending = ListWrite { try await store.moveListItem(id, media: media, to: to, expecting: fence) }
    }
}
