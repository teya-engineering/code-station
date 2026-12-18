import SwiftUI
import StationCore

enum ExplorerSearchMode: CaseIterable {
    case names, contents

    var title: String {
        switch self {
        case .names: "File names"
        case .contents: "Contents"
        }
    }

    // The stroke that opens the dialog straight in this mode.
    func keys(in bindings: KeyBindings) -> String {
        switch self {
        case .names: "⇧⇧"
        case .contents: bindings.keys(for: .findInFiles)?.compactLabel ?? ""
        }
    }
}

// One dialog for both kinds of search. Each mode keeps the model it had as a dialog of
// its own, and the query is handed across on a switch, so switching never loses what
// was typed. Each model reads the disk only the first time its mode is shown.
//
// The match options and the file types belong to the contents search alone. A file name
// is matched loosely against its whole path, where a type can simply be typed.
@MainActor
@Observable
final class ExplorerFindModel {
    enum ResultsState: Equatable {
        case prompt
        case loading
        case empty
        case matches
        // The text is read as a pattern, and it does not parse.
        case invalidPattern
    }

    enum Result {
        case file(FileNode)
        case line(FindInFilesMatch)
    }

    let names: ExplorerSearchModel
    let contents: FindInFilesModel
    private(set) var mode: ExplorerSearchMode
    var query: String {
        didSet { handOver() }
    }

    @ObservationIgnored private var loads: [ExplorerSearchMode: Task<Void, Never>] = [:]

    init(root: String, includeHidden: Bool, mode: ExplorerSearchMode, query: String,
         options: FileTextSearchOptions = FileTextSearchOptions(), types: FileTypeFilter = FileTypeFilter()) {
        names = ExplorerSearchModel(root: root, includeHidden: includeHidden)
        contents = FindInFilesModel(root: root, includeHidden: includeHidden, options: options, types: types)
        self.mode = mode
        self.query = query
        handOver()
    }

    var root: String { names.root }
    var includeHidden: Bool { names.includeHidden }

    func show(_ mode: ExplorerSearchMode) {
        self.mode = mode
        handOver()
        prepare()
    }

    func prepare() {
        guard loads[mode] == nil else { return }
        let names = names, contents = contents
        loads[mode] = switch mode {
        case .names: Task { await names.load() }
        case .contents: Task { await contents.load() }
        }
    }

    func cancel() {
        loads.values.forEach { $0.cancel() }
    }

    func moveSelection(by offset: Int) {
        switch mode {
        case .names: names.moveSelection(by: offset)
        case .contents: contents.moveSelection(by: offset)
        }
    }

    var selected: Result? {
        switch mode {
        case .names: names.selected.map(Result.file)
        case .contents: contents.selected.map(Result.line)
        }
    }

    var resultsState: ResultsState {
        if query.isBlank { return .prompt }
        switch mode {
        case .names:
            if names.loading { return .loading }
            return names.matches.isEmpty ? .empty : .matches
        case .contents:
            let problem = contents.result.problem != nil
            // A pattern being typed stays wrong until its search says otherwise, so the
            // pane does not flash a spinner on every key.
            if contents.loading || (contents.isStale && contents.matches.isEmpty && !problem) {
                return .loading
            }
            if problem { return .invalidPattern }
            return contents.matches.isEmpty ? .empty : .matches
        }
    }

    // What the header says beside the title once there is an answer to give.
    var summary: String? {
        guard resultsState == .matches || resultsState == .empty else { return nil }
        switch mode {
        case .names: return names.matches.isEmpty ? "No files" : counted(names.matches.count, "file")
        case .contents: return contents.result.summary
        }
    }

    // Only the model on screen is searched, so typing in one mode does not run the
    // other mode's search in the background.
    private func handOver() {
        switch mode {
        case .names: names.query = query
        case .contents: contents.query = query
        }
    }
}

struct ExplorerFindDialog: View {
    @Bindable var model: ExplorerFindModel
    let open: (ExplorerFindModel.Result) -> Void
    let close: () -> Void

    @FocusState private var fieldFocused: Bool
    @FocusState private var typeFieldFocused: Bool
    @Namespace private var thumb
    @State private var typesOpen = false
    // Goes up on every change of filter, and a line runs across the top of the results
    // each time, so a click that leaves the list as it was still gets an answer.
    @State private var sweeps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.keyBindings) private var keyBindings

    private var searchesContents: Bool { model.mode == .contents }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline) {
                Text(searchesContents ? "Find in files" : "Find a file")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.md)
                if let summary = model.summary {
                    Text(summary)
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .motion(Motion.control, value: model.contents.filterLandings)
                        .transition(.fadeIn)
                }
            }
            .arrives(after: 0.04, rising: Space.xs)

            HStack(spacing: Space.xs) {
                ForEach(ExplorerSearchMode.allCases, id: \.self) { mode in
                    ChoicePill(title: "\(mode.title)  \(mode.keys(in: keyBindings))", selected: model.mode == mode, thumb: thumb) {
                        typesOpen = false
                        model.show(mode)
                        fieldFocused = true
                    }
                    .accessibilityLabel(mode.title)
                    .accessibilityHint(mode == .names ? "Shift twice" : "Control H")
                    .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Search by")
            .arrives(after: 0.08, rising: Space.xs)

            field
                .arrives(after: 0.12, rising: Space.xs)

            if searchesContents {
                ExplorerFindTypeRow(kinds: model.contents.kinds, types: typeFilter, isOpen: typesOpen) {
                    if typesOpen { closeTypes() } else { typesOpen = true }
                }
                .arrives(after: 0.16, rising: Space.xs)
                .transition(.fold)
            }

            // The room the type row gives up in File names mode goes to the results, so
            // the dialog stands as tall in either mode.
            results
                .frame(height: FindMetrics.results + (searchesContents ? 0 : ControlHeight.sm + Space.lg))
                .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field.opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Theme.border))
                .overlay(alignment: .top) {
                    if sweeps > 0 && !reduceMotion {
                        LandedLine(colour: Theme.accent)
                            .frame(height: FindMetrics.sweep)
                            .id(sweeps)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.control))
                .motion(Motion.reveal, value: model.resultsState)
                .arrives(after: 0.2, rising: Space.xs)

            HStack(spacing: Space.lg) {
                Group {
                    (Text("↑ ↓").font(Font.mono(Typography.Size.micro)) + Text(" to move"))
                    (Text("↩").font(Font.mono(Typography.Size.micro)) + Text(" to open"))
                    (Text("esc").font(Font.mono(Typography.Size.micro)) + Text(" to close"))
                }
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                if searchesContents && model.contents.filtersOn {
                    InlineLink(title: "Reset filters", size: Typography.Size.caption) {
                        model.contents.resetFilters()
                        filterChanged()
                    }
                    .transition(.hoverReveal)
                }
            }
            .font(Typography.caption)
            .frame(height: Space.xl)
            .arrives(after: 0.24)
        }
        .padding(Space.pane)
        .motion(Motion.control, value: model.mode)
        .overlayPreferenceValue(ExplorerFindTypeAnchor.self) { anchor in
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    if typesOpen, searchesContents, let anchor {
                        let more = proxy[anchor]
                        let trailing = proxy.size.width - Space.pane - FindMetrics.typePanelWidth
                        // A click anywhere else puts the panel away, the way a menu goes.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { closeTypes() }
                            .accessibilityHidden(true)
                        ExplorerFindTypePanel(kinds: model.contents.kinds, types: typeFilter,
                                              focused: $typeFieldFocused, close: closeTypes)
                            .offset(x: max(Space.pane, min(more.minX, trailing)), y: more.maxY + Space.sm)
                            .transition(.popover(reduceMotion: reduceMotion))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background { optionKeys }
        .onExitCommand { if typesOpen { closeTypes() } else { close() } }
        .onChange(of: model.summary) { _, summary in
            if let summary { AccessibilityNotification.Announcement(summary).post() }
        }
        .task {
            fieldFocused = true
            model.prepare()
        }
        .onDisappear { model.cancel() }
    }

    private var field: some View {
        let placeholder = searchesContents ? "Find in files" : "Search files"
        let invalid = model.resultsState == .invalidPattern
        return HStack(spacing: Space.md) {
            Image(systemName: "magnifyingglass")
                .font(Typography.label)
                .foregroundStyle(RailTool.find.mark)
                .accessibilityHidden(true)
            TextField(placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(Typography.body)
                .focused($fieldFocused)
                .onSubmit { if let selected = model.selected { open(selected) } }
                // The field's own editor takes the arrows to move the cursor before a move
                // command is sent, so they are caught as key presses first.
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    model.moveSelection(by: press.key == .upArrow ? -1 : 1)
                    return .handled
                }
                .onExitCommand(perform: close)
                .accessibilityLabel(placeholder)
            if searchesContents {
                HStack(spacing: Space.xxs) {
                    Hairline(Theme.border, axis: .vertical)
                        .frame(height: Space.xl)
                        .padding(.trailing, Space.xs)
                    FieldToggle(glyph: "Aa", name: "Match case",
                                hint: keyBindings.tooltip("Match case", for: .findMatchCase),
                                isOn: option(\.matchCase))
                    FieldToggle(glyph: "ab", cupped: true, name: "Whole words",
                                hint: keyBindings.tooltip("Whole words", for: .findWholeWords),
                                isOn: option(\.wholeWords))
                    FieldToggle(glyph: ".*", name: "Pattern, regular expression",
                                hint: keyBindings.tooltip("Pattern (regex)", for: .findPattern),
                                isOn: option(\.pattern))
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("How the text is matched")
                .transition(.fold)
            }
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, searchesContents ? Space.xs : Space.lg)
        .frame(height: ControlHeight.lg)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field))
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .stroke(invalid ? Theme.warningText : fieldFocused ? Theme.accent : Theme.border))
        .motion(Motion.control, value: invalid)
    }

    // The keys that turn the match options on and off. A key equivalent belongs to a
    // button, so they are drawn as buttons and kept out of sight.
    private var optionKeys: some View {
        ZStack {
            Button("") { option(\.matchCase).wrappedValue.toggle() }.appShortcut(.findMatchCase)
            Button("") { option(\.wholeWords).wrappedValue.toggle() }.appShortcut(.findWholeWords)
            Button("") { option(\.pattern).wrappedValue.toggle() }.appShortcut(.findPattern)
        }
        .buttonStyle(.plain)
        .opacity(0)
        .disabled(!searchesContents)
        .accessibilityHidden(true)
    }

    // MARK: - Filters

    private func option(_ path: WritableKeyPath<FileTextSearchOptions, Bool>) -> Binding<Bool> {
        Binding {
            model.contents.options[keyPath: path]
        } set: { isOn in
            model.contents.options[keyPath: path] = isOn
            filterChanged()
        }
    }

    private var typeFilter: Binding<FileTypeFilter> {
        Binding {
            model.contents.types
        } set: { types in
            guard types != model.contents.types else { return }
            model.contents.types = types
            filterChanged()
        }
    }

    // Typing carries on from where it was after a click on a filter. While the type panel
    // is open its own field keeps the keyboard, since more ticks are likely to follow.
    private func filterChanged() {
        sweeps += 1
        if !typesOpen { fieldFocused = true }
    }

    private func closeTypes() {
        typesOpen = false
        fieldFocused = true
    }

    // MARK: - Results

    @ViewBuilder private var results: some View {
        switch model.resultsState {
        case .prompt:
            message(searchesContents ? "Start typing to find text in files" : "Start typing to find a file",
                    detail: promptDetail)
                .transition(.fadeIn)
        case .loading:
            HStack(spacing: Space.md) {
                LoopSpinner(size: 14)
                Text("Reading files...")
            }
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.fadeIn)
        case .invalidPattern:
            message("That pattern is not complete",
                    detail: "\(model.contents.result.problem ?? "") Finish the pattern, or search for these exact characters.",
                    warns: true,
                    ways: [Way(title: "Search as plain text") { option(\.pattern).wrappedValue = false }])
                .transition(.fadeIn)
        case .empty:
            emptyMessage
                .transition(.fadeIn)
        case .matches:
            Group {
                // The list that is left goes at once, so the two are never drawn over
                // each other while one fades.
                switch model.mode {
                case .names: nameResults.transition(.fadeIn)
                case .contents: contentResults.transition(.fadeIn)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Results")
            .transition(.fadeIn)
        }
    }

    // With nothing typed there is no list to show the options at work, so the hint says
    // which ones are in force.
    private var promptDetail: String {
        guard searchesContents else { return "Matches the name and the folders above it." }
        let contents = model.contents
        var notes = [contents.options.matchCase ? "Case matters." : "Case does not matter."]
        if contents.options.wholeWords { notes.append("Whole words only.") }
        if contents.options.pattern { notes.append("The text is read as a pattern.") }
        if contents.types.isOn { notes.append("Only \(contents.types.words) files are searched.") }
        return notes.joined(separator: " ")
    }

    // A filter that leaves nothing may be what hides the answer, so each one that could
    // be is offered as a single click back.
    @ViewBuilder private var emptyMessage: some View {
        if searchesContents {
            let contents = model.contents
            let ways = [
                contents.types.isOn ? Way(title: "Search all files") { typeFilter.wrappedValue = FileTypeFilter() } : nil,
                contents.options.matchCase
                    ? Way(title: "Turn off Match case") { option(\.matchCase).wrappedValue = false } : nil,
                contents.options.wholeWords
                    ? Way(title: "Turn off Whole words") { option(\.wholeWords).wrappedValue = false } : nil
            ].compactMap { $0 }
            message("No matches for “\(model.query.trimmed)”"
                        + (contents.types.isOn ? " in \(contents.types.words) files" : ""),
                    detail: ways.isEmpty ? emptyDetail : "The filters may be hiding it.",
                    ways: ways)
        } else {
            message("No matching files", detail: emptyDetail)
        }
    }

    private var emptyDetail: String? {
        var notes: [String] = []
        if !model.includeHidden {
            notes.append("Hidden files are off. Turn them on in the ••• menu to search those too.")
        }
        if searchesContents && model.contents.limited {
            notes.append("Some files were left out because this folder has more than 32 MB of text.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    private var nameResults: some View {
        let names = model.names
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Space.xxs) {
                    ForEach(Array(names.matches.enumerated()), id: \.element.path) { index, node in
                        nameRow(node, index: index).id(node.path)
                    }
                }
                .padding(Space.xs)
            }
            .onChange(of: names.selectedIndex) {
                if let path = names.selected?.path {
                    withAnimation(reduceMotion ? nil : Motion.hover) { proxy.scrollTo(path, anchor: .center) }
                }
            }
        }
    }

    private func nameRow(_ node: FileNode, index: Int) -> some View {
        let selected = model.names.selectedIndex == index
        let path = node.path.pathRelative(to: model.root) ?? node.path
        let directory = (path as NSString).deletingLastPathComponent
        // The name is marked the way a line is, so a hit reads the same in both modes.
        let name = FileTextLine(number: 0, text: node.name,
                                hits: FileFind.search(model.query.trimmed, in: node.name).matches)

        return Button {
            model.names.select(index)
        } label: {
            HStack(spacing: Space.md) {
                Image(systemName: "doc")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: Space.xl)
                Text(name.highlighted)
                    .font(Typography.detail.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !directory.isEmpty && directory != "." {
                    Text(directory)
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: Space.md)
            }
            .padding(.horizontal, Space.md)
            .frame(height: FindMetrics.fileRow)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(selected ? Theme.card : .clear))
            .overlay(RoundedRectangle(cornerRadius: Radius.inset).stroke(selected ? Theme.border : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset)
        .simultaneousGesture(TapGesture(count: 2).onEnded { open(.file(node)) })
        .accessibilityLabel(directory.isEmpty || directory == "." ? node.name : "\(node.name), in \(directory)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var contentResults: some View {
        let contents = model.contents
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xxs) {
                    let starts = groupStarts
                    ForEach(Array(contents.result.files.enumerated()), id: \.element.id) { group, matches in
                        fileRow(matches)
                            .padding(.top, group == 0 ? 0 : Space.xs)
                            .transition(arrival(of: matches.lines.first.map { FindInFilesMatch(file: matches.file, line: $0).id }))
                        // Rows are keyed by file and line, not by place in the list. The lazy
                        // stack keeps rows by key, and a place reused by the next query would
                        // show the old query's line.
                        let rows = starts[group]..<(starts[group] + matches.lines.count)
                        ForEach(Array(zip(rows, contents.matches[rows])), id: \.1.id) { index, match in
                            lineRow(match, index: index)
                                .transition(arrival(of: match.id))
                        }
                    }
                    if contents.result.hasMore {
                        loadingMoreRow
                            // Keyed on the count, so a page too short to push this row
                            // out of view still asks for the one after it.
                            .task(id: contents.matches.count) { contents.loadMore() }
                    }
                    if contents.limited {
                        footnote("Some files were left out because this folder has more than 32 MB of text.")
                    }
                    if contents.result.slow {
                        footnote("Some files took too long to match against this pattern and were left early.")
                    }
                }
                .padding(Space.xs)
                // Rows that are still listed after a change of filter slide to their new
                // places. A result that typing brought swaps in at once.
                .motion(Motion.control, value: contents.filterLandings)
            }
            .onChange(of: contents.selectedIndex) {
                if let selected = contents.selected {
                    withAnimation(reduceMotion ? nil : Motion.hover) { proxy.scrollTo(selected.id, anchor: .center) }
                }
            }
        }
    }

    // A line that a change of filter brought in fades up in its turn. Every other row is
    // simply there, and a row that goes leaves at once.
    private func arrival(of id: String?) -> AnyTransition {
        guard !reduceMotion, let id, let turn = model.contents.arrivals[id] else { return .identity }
        let wait = Motion.stagger * Double(min(turn, Arrivals.limit))
        return .asymmetric(insertion: .opacity.animation(Motion.reveal.delay(wait)), removal: .identity)
    }

    // Where each file's lines start in the flat list the selection moves through.
    private var groupStarts: [Int] {
        var next = 0
        return model.contents.result.files.map { group in
            defer { next += group.lines.count }
            return next
        }
    }

    private func fileRow(_ matches: FileTextMatches) -> some View {
        let path = matches.file.path.pathRelative(to: model.root) ?? matches.file.path
        let directory = (path as NSString).deletingLastPathComponent

        return HStack(spacing: Space.md) {
            Image(systemName: "doc")
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .frame(width: Space.xl)
            Text(matches.file.name)
                .font(Typography.detail.weight(.medium))
                .lineLimit(1)
                .layoutPriority(1)
            if !directory.isEmpty && directory != "." {
                Text(directory)
                    .font(Font.mono(Typography.Size.micro))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: Space.md)
            Text("\(matches.lines.count)")
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, Space.md)
        .frame(height: FindMetrics.fileRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(matches.file.name), \(counted(matches.lines.count, "match", plural: "matches"))")
        .accessibilityAddTraits(.isHeader)
    }

    private var loadingMoreRow: some View {
        HStack(spacing: Space.md) {
            LoopSpinner(size: 14)
            Text("Finding more...")
        }
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: FindMetrics.fileRow)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(Typography.caption)
            .foregroundStyle(.secondary)
            .padding(Space.md)
    }

    private func lineRow(_ match: FindInFilesMatch, index: Int) -> some View {
        let selected = model.contents.selectedIndex == index
        let line = match.line

        return Button {
            model.contents.select(index)
        } label: {
            HStack(spacing: Space.md) {
                Text(verbatim: "\(line.number)")
                    .font(Font.mono(Typography.Size.micro, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .frame(width: FindMetrics.lineNumber, alignment: .trailing)
                Text(line.highlighted)
                    .font(Typography.data)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.md)
            .frame(height: FindMetrics.lineRow)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(selected ? Theme.card : .clear))
            .overlay(RoundedRectangle(cornerRadius: Radius.inset).stroke(selected ? Theme.border : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset)
        .simultaneousGesture(TapGesture(count: 2).onEnded { open(.line(match)) })
        .accessibilityLabel("Line \(line.number) in \(match.file.name): \(line.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // A way out of a pane that has nothing to list.
    private struct Way {
        let title: String
        let take: () -> Void
    }

    private func message(_ text: String, detail: String?, warns: Bool = false, ways: [Way] = []) -> some View {
        VStack(spacing: Space.sm) {
            Text(text)
                .font(Typography.detail)
                .foregroundStyle(warns ? AnyShapeStyle(Theme.warningText) : AnyShapeStyle(.secondary))
            if let detail {
                Text(detail)
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
            }
            if !ways.isEmpty {
                // Side by side while they fit, and stacked once three of them do not.
                let buttons = ForEach(ways, id: \.title) { way in
                    ActionButton(title: way.title, tone: .outlined, height: ControlHeight.md, action: way.take)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.md) { buttons }
                    VStack(spacing: Space.md) { buttons }
                }
                .padding(.top, Space.sm)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
