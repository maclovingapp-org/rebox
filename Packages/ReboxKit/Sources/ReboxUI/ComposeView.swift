import ReboxCore
import SwiftUI
import UniformTypeIdentifiers

public struct ComposeView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Bindable var composer: Composer
    @State private var isAttaching = false
    @State private var isDropTarget = false
    @FocusState private var focus: Field?

    private enum Field { case to, cc, bcc, subject, body }

    public init(composer: Composer) { self.composer = composer }

    public var body: some View {
        VStack(spacing: 0) {
            fields
            Hairline()
            editor
            attachments
            if let error = composer.error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.caution).accessibilityHidden(true)
                    Text(error).font(.small).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button { composer.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Palette.secondary).accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Palette.fill)
            }
            Hairline()
            footer
        }
        .font(.regular)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .background(Palette.ground)
        .containerBackground(Palette.ground, for: .window)
        .navigationTitle(composer.title)
        .frame(minWidth: 520, minHeight: 420)
        .dropDestination(for: URL.self) { urls, _ in composer.attach(urls); return true } isTargeted: { isDropTarget = $0 }
        .overlay { if isDropTarget { Rectangle().strokeBorder(Palette.accent, lineWidth: 2).padding(4).allowsHitTesting(false) } }
        .fileImporter(isPresented: $isAttaching, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { composer.attach(urls) }
        }
        .background(WindowGuard(composer: composer))
        .onChange(of: composer.isFinished) { if composer.isFinished { dismiss() } }
        .onDisappear { state.close(composer) }
        .onAppear { focus = composer.fixedRecipients ? .body : .to }
        .disabled(composer.isSending)
    }

    private var fields: some View {
        VStack(spacing: 0) {
            line("From") {
                if composer.canChooseSender, state.model.senders.count > 1 {
                    FlatPicker(title: "From", current: composer.sender?.label ?? "Choose", selection: $composer.sender) {
                        ForEach(state.model.senders) { Text($0.label).tag(Optional($0)) }
                    }
                    Spacer(minLength: 0)
                } else if composer.sender?.inboxID != nil {
                    Text(composer.sender?.label ?? "").foregroundStyle(Palette.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                if let sender = composer.sender, sender.inboxID == nil {
                    TextField("From", text: $composer.customFrom, prompt: Text(verbatim: "")).textFieldStyle(.plain)
                        .placeholder("Name <you@yourdomain.com>", isShown: composer.customFrom.isEmpty).accessibilityLabel("From")
                }
            }
            .onChange(of: composer.sender) { if let sender = composer.sender, sender.inboxID == nil { composer.customFrom = sender.address } }
            Hairline()
            line("To") {
                if composer.fixedRecipients {
                    Text(([composer.to] + (composer.replyAll ? composer.replyAllCopies : [])).joined(separator: ", ")).lineLimit(2).textSelection(.enabled)
                    Spacer(minLength: 8)
                    if !composer.replyAllCopies.isEmpty {
                        Toggle("Reply all", isOn: $composer.replyAll).toggleStyle(.checkbox)
                    }
                } else {
                    TextField("", text: $composer.to).textFieldStyle(.plain).focused($focus, equals: .to).accessibilityLabel("To")
                }
                if !composer.showsCopies {
                    Button("Cc Bcc") { composer.showsCopies = true; focus = .cc }.buttonStyle(.plain).foregroundStyle(Palette.secondary).accessibilityLabel("Show Cc and Bcc")
                }
            }
            if composer.showsCopies {
                Hairline()
                line("Cc") { TextField("", text: $composer.cc).textFieldStyle(.plain).focused($focus, equals: .cc).accessibilityLabel("Cc") }
                Hairline()
                line("Bcc") { TextField("", text: $composer.bcc).textFieldStyle(.plain).focused($focus, equals: .bcc).accessibilityLabel("Bcc") }
            }
            Hairline()
            line("Subject") { TextField("", text: $composer.subject).textFieldStyle(.plain).focused($focus, equals: .subject).accessibilityLabel("Subject") }
        }
    }

    private func line(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.label).textCase(.uppercase).foregroundStyle(Palette.tertiary).frame(width: 64, alignment: .leading).accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
    }

    private var editor: some View {
        TextEditor(text: $composer.text)
            .font(.message)
            .lineSpacing(4)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .body)
            .background(CaretAtTop(isFocused: focus == .body))
            .padding(.horizontal, 11)
            .padding(.vertical, 14)
            .disabled(composer.isLoading)
            .overlay { if composer.isLoading, composer.error == nil { ProgressView().controlSize(.small) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if composer.isForward {
                    Text("The original message and its attachments are added below your note.")
                        .font(.small).foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
            .accessibilityLabel("Message")
    }

    @ViewBuilder private var attachments: some View {
        if !composer.files.isEmpty || !composer.savedFiles.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(composer.savedFiles) { file in chip(file.displayName, size: file.size) { composer.removeSavedFiles() } }
                    ForEach(Array(composer.files.enumerated()), id: \.offset) { index, file in
                        chip(file.name, size: file.data.count) { composer.files.remove(at: index) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
        }
    }

    private func chip(_ name: String, size: Int?, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "paperclip").foregroundStyle(Palette.secondary)
            Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
            if let size { Text(size.formatted(.byteCount(style: .file))).font(.small).foregroundStyle(Palette.secondary) }
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.tertiary) }.buttonStyle(.plain).accessibilityLabel("Remove \(name)")
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .font(.small)
        .boxed()
    }

    private var footer: some View {
        HStack(spacing: 10) {
            BarButton("Attach Files", symbol: "paperclip") { isAttaching = true }
            Spacer()
            if composer.isBusy { ProgressView().controlSize(.small) }
            if composer.canSaveDraft {
                Button("Save Draft") { Task { if await composer.saveDraft() { state.model.notice = nil } } }
                    .buttonStyle(.flat)
                    .keyboardShortcut("s")
                    .disabled(composer.isBusy || !composer.isDirty)
            }
            Button(composer.isSending ? "Sending…" : "Send") { Task { await composer.send() } }
                .buttonStyle(.flat(.primary))
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .help("Send (⇧⌘D)")
                .disabled(composer.isBusy || composer.isLoading)
        }
        .padding(12)
    }
}

/// Asks before a window with unsaved writing closes.
private struct WindowGuard: NSViewRepresentable {
    let composer: Composer

    func makeNSView(context: Context) -> Holder { Holder(composer: composer) }
    func updateNSView(_ view: Holder, context: Context) {
        let dirty = composer.isDirty
        // Shows the unsaved dot in the close button.
        Task { view.window?.isDocumentEdited = dirty }
    }

    final class Holder: NSView {
        let composer: Composer
        private var proxy: Proxy?

        init(composer: Composer) {
            self.composer = composer
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, proxy == nil else { return }
            let proxy = Proxy(composer: composer, wrapped: window.delegate)
            self.proxy = proxy
            window.delegate = proxy
        }
    }

    /// Stands in front of SwiftUI's own window delegate and passes everything else on to it.
    final class Proxy: NSObject, NSWindowDelegate {
        let composer: Composer
        // Only read on the main thread; the Objective-C runtime asks from there.
        nonisolated(unsafe) weak var wrapped: NSWindowDelegate?

        init(composer: Composer, wrapped: NSWindowDelegate?) {
            self.composer = composer
            self.wrapped = wrapped
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || wrapped?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { wrapped }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if composer.isSending { return false }
            guard composer.isDirty else { return wrapped?.windowShouldClose?(sender) ?? true }
            let alert = NSAlert()
            alert.messageText = composer.canSaveDraft ? "Save this message as a draft?" : "Discard this message?"
            alert.informativeText = composer.canSaveDraft ? "Drafts are saved in Resend, so you can finish them anywhere." : "It hasn’t been sent."
            if composer.canSaveDraft { alert.addButton(withTitle: "Save Draft") }
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            let discard = alert.addButton(withTitle: "Discard")
            discard.hasDestructiveAction = true
            alert.beginSheetModal(for: sender) { [composer] response in
                let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                switch composer.canSaveDraft ? index : index + 1 {
                case 0: Task { if await composer.saveDraft() { composer.discard(); sender.close() } }
                case 2: composer.discard(); sender.close()
                default: break
                }
            }
            return false
        }
    }
}

/// Starts writing above the signature and the quoted message. A text editor puts the cursor at the end.
private struct CaretAtTop: NSViewRepresentable {
    let isFocused: Bool

    final class Coordinator { var isDone = false }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        guard isFocused, !coordinator.isDone else { return }
        // The editor becomes first responder after this update.
        DispatchQueue.main.async {
            guard !coordinator.isDone, let text = view.window?.firstResponder as? NSTextView, !text.isFieldEditor else { return }
            coordinator.isDone = true
            // A saved draft has no empty first line, so its cursor stays where it is.
            guard text.string.hasPrefix("\n") else { return }
            text.setSelectedRange(NSRange(location: 0, length: 0))
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }
}
