import AppKit
import SwiftUI

// MARK: - Model

struct Answer: Decodable {
    let found: Bool
    let number, question, details: String
    let choices: [String]
    let questionTables: [DataTable]
    let answer: String
    let answerTables: [DataTable]
    let why: String
}

struct DataTable: Decodable {
    let title: String
    let columns: [String]
    let rows: [[String]]

    var columnCount: Int { max(columns.count, rows.map(\.count).max() ?? 0) }

    /// Rows can come back uneven, so a missing cell is blank.
    func cell(_ row: [String], _ column: Int) -> String { row.indices.contains(column) ? row[column] : "" }

    func isNumeric(_ column: Int) -> Bool {
        let values = rows.map { cell($0, column) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
        return !values.isEmpty && !values.contains { $0.contains(where: \.isLetter) }
    }
}

/// One line of solve.py output.
struct SolverMessage: Decodable {
    var status: String?
    var result: Answer?
    var error: String?
}

struct Card: Identifiable {
    enum State {
        case thinking(String)
        case solved(Answer)
        case failed(String, canRetry: Bool = true)
    }
    let id = UUID()
    let snapshot: URL
    var state = State.thinking("Thinking")
    var started = Date()

    var isThinking: Bool { if case .thinking = state { true } else { false } }
}

@MainActor @Observable
final class Stack {
    private(set) var cards: [Card] = []
    private(set) var isCapturing = false
    var isCollapsed = false
    @ObservationIgnored private var solvers: [UUID: Process] = [:]
    @ObservationIgnored lazy var panel = StackPanel(stack: self)

    private static let support = URL.applicationSupportDirectory.appending(path: "StudyStack")
    private static let snapshots = URL.temporaryDirectory.appending(path: "StudyStack")

    var thinkingCount: Int { cards.count(where: \.isThinking) }

    func snapshot() {
        guard !isCapturing else { return }
        // Without this macOS silently captures only the wallpaper.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { return askForScreenRecording() }

        // Ask for access to the screenshot folder now, not after a question has been captured.
        guard (try? Self.screenshots(in: Self.screenshotFolder, since: .now)) != nil else { return explainFolderAccess() }

        let capture = Process(), errors = Pipe(), started = Date()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        // The Cmd+Shift+5 toolbar. It won't start without a path, then saves to the screenshot folder anyway.
        capture.arguments = ["-i", "-U", "-J", "selection", Self.snapshots.appending(path: "unused.png").path]
        capture.standardError = errors

        // Step aside so the Stack never covers the question.
        let wasVisible = panel.isVisible
        panel.orderOut(nil)
        isCapturing = true
        capture.terminationHandler = { _ in
            let problem = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self)
            Task { @MainActor in
                self.isCapturing = false
                if wasVisible { self.panel.orderFrontRegardless() }
                if problem.hasPrefix("screencapture:") { return self.alert("The capture toolbar didn't open", problem) }
                await self.collect(since: started)
            }
        }
        do { try capture.run() } catch {
            isCapturing = false
            if wasVisible { panel.orderFrontRegardless() }
        }
    }

    /// Moves the new screenshot out of the user's screenshot folder. Finding none means the capture was cancelled.
    private func collect(since started: Date) async {
        guard Self.screenshotSetting("target") ?? "file" == "file" else {
            return alert("Snapshots need to be saved to a folder",
                         "In the capture toolbar, click Options and choose Documents or Desktop under Save To. Then take the snapshot again.")
        }
        do {
            try FileManager.default.createDirectory(at: Self.snapshots, withIntermediateDirectories: true)
            var found = try Self.screenshots(in: Self.screenshotFolder, since: started)
            for _ in 0..<10 where found.isEmpty {  // macOS can finish tagging the file just after the toolbar closes
                try await Task.sleep(for: .milliseconds(200))
                found = try Self.screenshots(in: Self.screenshotFolder, since: started)
            }
            for screenshot in found {
                let file = Self.snapshots.appending(path: "\(UUID().uuidString).png")
                try FileManager.default.moveItem(at: screenshot, to: file)
                add(file)
            }
        } catch {
            alert("Couldn't open the snapshot", error.localizedDescription)
        }
    }

    /// Only files macOS itself tagged as screenshots, so nothing else in the folder is ever touched.
    // ponytail: PNG only, the macOS default. Convert in solve.py if the screenshot format is ever changed.
    static func screenshots(in folder: URL, since: Date) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]).filter {
            guard $0.pathExtension.lowercased() == "png",
                  let created = try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate, created >= since else { return false }
            return getxattr($0.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
        }
    }

    static var screenshotFolder: URL {
        URL(filePath: ((screenshotSetting("location") ?? "~/Desktop") as NSString).expandingTildeInPath)
    }

    /// Newer macOS versions keep separate settings for screenshots and recordings.
    private static func screenshotSetting(_ key: String) -> String? {
        let domain = "com.apple.screencapture" as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue("\(key)-screenshot" as CFString, domain)
            ?? CFPreferencesCopyAppValue(key as CFString, domain)) as? String
    }

    func add(_ snapshot: URL) {
        let card = Card(snapshot: snapshot)
        cards.append(card)
        show()
        solve(card.id)
    }

    func retry(_ id: UUID) {
        update(id) { $0.state = .thinking("Thinking"); $0.started = .now }
        solve(id)
    }

    func dismiss(_ id: UUID) {
        solvers.removeValue(forKey: id)?.terminate()
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: cards.remove(at: index).snapshot)
    }

    func clear() { cards.map(\.id).forEach(dismiss) }

    func show() {
        isCollapsed = false
        panel.setCollapsed(false)
        panel.orderFrontRegardless()
    }

    func toggleCollapsed() {
        isCollapsed.toggle()
        panel.setCollapsed(isCollapsed)
    }

    private func update(_ id: UUID, _ change: (inout Card) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        change(&cards[index])
    }

    private func solve(_ id: UUID) {
        guard let card = cards.first(where: { $0.id == id }),
              let script = Bundle.main.url(forResource: "solve", withExtension: "py") else { return }
        let solver = Process(), output = Pipe()
        solver.executableURL = Self.support.appending(path: "venv/bin/python")
        solver.arguments = [script.path, card.snapshot.path]
        solver.standardOutput = output
        solver.standardError = FileHandle.nullDevice
        do { try solver.run() } catch {
            return update(id) { $0.state = .failed("The solver isn't installed. Run build.sh again.") }
        }
        solvers[id] = solver

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard let message = try? decoder.decode(SolverMessage.self, from: Data(line.utf8)) else { continue }
                    update(id) { $0.state = Self.state(for: message) }
                }
            } catch {}
            solvers[id] = nil
            update(id) { if $0.isThinking { $0.state = .failed("The solver stopped early. Try again.") } }
        }
    }

    private static func state(for message: SolverMessage) -> Card.State {
        if let answer = message.result {
            return answer.found ? .solved(answer) : .failed("No question found in this snapshot. Dismiss it and take another.", canRetry: false)
        }
        if let error = message.error { return .failed(error) }
        return .thinking(message.status ?? "Thinking")
    }

    private func askForScreenRecording() {
        // The first request shows the system's own prompt; macOS never repeats it, so later ones need ours.
        guard UserDefaults.standard.bool(forKey: "askedForScreenRecording") else {
            return UserDefaults.standard.set(true, forKey: "askedForScreenRecording")
        }
        alert("Allow screen recording to take snapshots",
              "Turn on Study Stack in System Settings, then quit and reopen the app.", settings: "Privacy_ScreenCapture")
    }

    private func explainFolderAccess() {
        alert("Study Stack can't open your screenshot folder",
              "The capture toolbar saves to \(Self.screenshotFolder.path). Allow Study Stack to use that folder in System Settings, then try again.",
              settings: "Privacy_FilesAndFolders")
    }

    private func alert(_ title: String, _ message: String, settings pane: String? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: pane == nil ? "OK" : "Open System Settings")
        if pane != nil { alert.addButton(withTitle: "Not Now") }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, let pane {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
    }
}

// MARK: - Floating panel

/// Floats over every Space and full-screen app without taking focus from the study guide.
final class StackPanel: NSPanel {
    static let headerHeight: CGFloat = 44
    private static let minimum = NSSize(width: 280, height: 240)
    private var expandedHeight: CGFloat = 0

    init(stack: Stack) {
        // 20% of the screen's width across, 40% of its width tall.
        let screen = NSScreen.main ?? NSScreen.screens[0], area = screen.visibleFrame
        let size = NSSize(width: max(Self.minimum.width, screen.frame.width * 0.2),
                          height: min(area.height - 32, screen.frame.width * 0.4))
        super.init(contentRect: NSRect(x: area.maxX - size.width - 16, y: area.maxY - size.height - 16,
                                       width: size.width, height: size.height),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        title = "Stack"
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        minSize = Self.minimum
        let host = NSHostingView(rootView: StackView(stack: stack))
        host.sizingOptions = []
        contentView = host
    }

    override var canBecomeKey: Bool { true }

    func setCollapsed(_ collapsed: Bool) {
        let isCollapsed = frame.height <= Self.headerHeight
        guard collapsed != isCollapsed else { return }
        if collapsed { expandedHeight = frame.height }
        let height = collapsed ? Self.headerHeight : expandedHeight
        minSize.height = collapsed ? height : Self.minimum.height
        maxSize.height = collapsed ? height : .greatestFiniteMagnitude
        var target = frame
        target.origin.y += frame.height - height  // keep the top edge where it is
        target.size.height = height
        if !collapsed, let area = screen?.visibleFrame { target.origin.y = max(target.origin.y, area.minY) }
        setFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

// MARK: - Views

struct StackView: View {
    let stack: Stack

    var body: some View {
        VStack(spacing: 0) {
            header
            if !stack.isCollapsed {
                Divider()
                if stack.cards.isEmpty {
                    empty
                } else {
                    list
                    Divider()
                    footer
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Stack").font(.headline)
            Text(summary)
                .font(.subheadline).monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            Spacer(minLength: 8)
            IconButton("Snapshot", icon: "camera.viewfinder", action: stack.snapshot)
            IconButton(stack.isCollapsed ? "Expand" : "Minimize",
                       icon: stack.isCollapsed ? "chevron.down" : "minus", action: stack.toggleCollapsed)
            IconButton("Close", icon: "xmark") { stack.panel.orderOut(nil) }
        }
        .lineLimit(1)
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: StackPanel.headerHeight)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
    }

    private var summary: String {
        if stack.thinkingCount > 0 { return "\(stack.thinkingCount) thinking" }
        return stack.cards.isEmpty ? "" : "\(stack.cards.count)"
    }

    /// Kept away from minimize and close, so a misclick can't wipe the Stack.
    private var footer: some View {
        Button("Clear All") { withAnimation(.easeOut(duration: 0.2)) { stack.clear() } }
            .controlSize(.small)
            .help("Remove every card and stop anything still thinking")
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text("Snapshot a question and its answer lands here.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Snapshot", systemImage: "camera.viewfinder", action: stack.snapshot)
                .buttonStyle(.glassProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(stack.cards) { card in
                        VStack(spacing: 0) {
                            if card.id != stack.cards.first?.id { Divider().padding(.leading, 48) }
                            CardView(card: card, retry: { stack.retry(card.id) }, dismiss: {
                                withAnimation(.easeOut(duration: 0.2)) { stack.dismiss(card.id) }
                            })
                        }
                        .id(card.id)
                        .transition(.opacity)
                    }
                }
            }
            .onChange(of: stack.cards.last?.id, initial: true) { old, new in
                guard let new else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(new, anchor: .top) }
            }
        }
    }
}

struct CardView: View {
    let card: Card
    let retry, dismiss: () -> Void
    static let numberWidth: CGFloat = 32
    @State private var showsQuestion = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            number.frame(width: Self.numberWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
            IconButton("Dismiss", icon: "xmark", size: .small, action: dismiss)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var number: some View {
        if case .solved(let answer) = card.state, !answer.number.isEmpty {
            Text(answer.number)
                .font(.body.weight(.medium)).monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel("Question \(answer.number)")
        } else {
            Image(systemName: icon).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private var icon: String {
        switch card.state {
        case .thinking: "ellipsis"
        case .solved: "checkmark"
        case .failed: "exclamationmark.triangle"
        }
    }

    /// Tables can need the room, so they may reach past the number and dismiss columns to the card's edges.
    private func tables(_ tables: [DataTable]) -> some View {
        ForEach(tables.indices, id: \.self) { TableView(table: tables[$0]) }
            .padding(.leading, -Self.numberWidth).padding(.trailing, -16).padding(.vertical, 4)
    }

    @ViewBuilder private var content: some View {
        switch card.state {
        case .thinking(let status):
            HStack(spacing: 8) {
                ThinkingLabel(text: status)
                Text(card.started, style: .timer)
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
        case .failed(let reason, let canRetry):
            Text(reason).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if canRetry { Button("Try Again", action: retry).controlSize(.small) }
        case .solved(let answer):
            Text(answer.answer).font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            tables(answer.answerTables)
            Text(answer.why).font(.callout)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Button { withAnimation(.easeOut(duration: 0.2)) { showsQuestion.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(showsQuestion ? "Hide question" : "Show question")
                    Image(systemName: "chevron.right").imageScale(.small)
                        .rotationEffect(.degrees(showsQuestion ? 90 : 0))
                }
                .font(.subheadline).foregroundStyle(.secondary).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showsQuestion {
                VStack(alignment: .leading, spacing: 6) {
                    Text(answer.question)
                    if !answer.details.isEmpty { Text(answer.details) }
                    tables(answer.questionTables)
                    if !answer.choices.isEmpty { Text(answer.choices.joined(separator: "\n")) }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }
}

struct TableView: View {
    let table: DataTable
    @State private var hasMore = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            titled.padding(.leading, CardView.numberWidth).padding(.trailing, 16)  // lined up with the card's text
            titled
            ScrollView(.horizontal) { titled.padding(.bottom, 10) }  // room for the scroll bar
                .scrollIndicatorsFlash(onAppear: true)
                .onScrollGeometryChange(for: Bool.self) {
                    $0.contentOffset.x + $0.containerSize.width < $0.contentSize.width - 1
                } action: { hasMore = $1 }
                .mask {  // fade the edge while there are columns past it
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, hasMore ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 40)
                    }
                }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titled: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !table.title.isEmpty { Text(table.title).fontWeight(.semibold) }
            grid
        }
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
            if table.columns.contains(where: { !$0.isEmpty }) {
                GridRow(alignment: .bottom) {
                    ForEach(0..<table.columnCount, id: \.self) { column in
                        text(table.cell(table.columns, column), column).fontWeight(.semibold)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            ForEach(table.rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(0..<table.columnCount, id: \.self) { column in
                        let heading = table.cell(table.columns, column), value = table.cell(table.rows[row], column)
                        text(value, column).accessibilityLabel(heading.isEmpty ? value : "\(heading): \(value)")
                    }
                }
            }
        }
    }

    /// Numbers line up on the right.
    private func text(_ value: String, _ column: Int) -> some View {
        let isNumeric = table.isNumeric(column)
        return NaturalWidth(limit: 150) {
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(isNumeric ? .trailing : .leading)
                .textSelection(.enabled)
        }
        .gridColumnAlignment(isNumeric ? .trailing : .leading)
    }
}

/// Takes the width its content wants up to a limit, then wraps. A Grid would otherwise squeeze columns until numbers break.
struct NaturalWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(limit, subviews[0].sizeThatFits(.unspecified).width.rounded(.up))
        return subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The one animated element: it breathes while Claude works, and holds still under Reduce Motion.
struct ThinkingLabel: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .phaseAnimator(reduceMotion ? [1] : [1, 0.5]) { label, opacity in
                label.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.9) }
    }
}

struct IconButton: View {
    enum Size: CGFloat { case small = 24, regular = 28 }
    let label, icon: String
    let size: Size
    let action: () -> Void
    @State private var isHovered = false

    init(_ label: String, icon: String, size: Size = .regular, action: @escaping () -> Void) {
        (self.label, self.icon, self.size, self.action) = (label, icon, size, action)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size == .small ? 10 : 12, weight: .semibold))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: size.rawValue, height: size.rawValue)
                .background(.primary.opacity(isHovered ? 0.1 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - App

@main
struct StudyStackApp: App {
    @State private var stack = Stack()

    var body: some Scene {
        MenuBarExtra {
            Button("Snapshot", systemImage: "camera.viewfinder", action: stack.snapshot)
            Button("Show Stack", systemImage: "square.stack", action: stack.show)
            Divider()
            Button("Clear All", systemImage: "trash", action: stack.clear).disabled(stack.cards.isEmpty)
            Divider()
            Button("Quit Study Stack") { stack.clear(); NSApp.terminate(nil) }
        } label: {
            Image(systemName: stack.thinkingCount > 0 ? "square.stack.fill" : "square.stack")
                .accessibilityLabel("Study Stack")
        }
    }
}
