import AppKit
import SwiftUI

// MARK: - Native NSTextView Wrapper with Full IME & Cmd+C/V/X/A/Z Support
struct MacScratchpadEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        let textView = ScratchpadTextView()
        textView.delegate = context.coordinator
        textView.onMouseDownActivate = onEditingActivated
        textView.placeholderString = placeholder
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        textView.textColor = NSColor.white.withAlphaComponent(0.92)
        textView.insertionPointColor = NSColor(calibratedRed: 0.40, green: 0.78, blue: 1.0, alpha: 1.0)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 0.35),
            .foregroundColor: NSColor.white
        ]
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? ScratchpadTextView else { return }
        textView.onMouseDownActivate = onEditingActivated
        textView.placeholderString = placeholder

        // Avoid clobbering active IME marked text composition
        if !textView.hasMarkedText(), textView.string != text {
            let selectedRanges = textView.selectedRanges
            textView.string = text
            let maxLen = (text as NSString).length
            let clampedRanges = selectedRanges.map { rangeValue -> NSValue in
                let r = rangeValue.rangeValue
                let loc = min(r.location, maxLen)
                let len = min(r.length, maxLen - loc)
                return NSValue(range: NSRange(location: loc, length: len))
            }
            textView.selectedRanges = clampedRanges
            textView.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacScratchpadEditor

        init(_ parent: MacScratchpadEditor) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.onEditingActivated()
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onEditingEnded()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? ScratchpadTextView else { return }
            if !textView.hasMarkedText() {
                parent.text = textView.string
            }
            textView.needsDisplay = true
        }
    }
}

final class ScratchpadTextView: NSTextView {
    var onMouseDownActivate: (() -> Void)?
    var placeholderString: String = ""

    override func mouseDown(with event: NSEvent) {
        onMouseDownActivate?()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: NSColor.white.withAlphaComponent(0.30)
            ]
            let inset = textContainerInset
            let pad = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + pad,
                y: inset.height,
                width: bounds.width - (inset.width + pad) * 2,
                height: bounds.height - inset.height * 2
            )
            placeholderString.draw(in: rect, withAttributes: attrs)
        }
    }

    /// Support standard Cmd+C/V/X/A/Z even in LSUIElement accessory apps without a visible Edit menu
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a":
                selectAll(nil)
                return true
            case "c":
                copy(nil)
                return true
            case "v":
                pasteAsPlainText(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "z":
                undoManager?.undo()
                return true
            default:
                break
            }
        } else if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Quick Notes View
struct QuickNotesView: View {
    @ObservedObject var store: NotesStore
    let onEditingActivated: () -> Void
    let onEditingEnded: () -> Void

    private var textBinding: Binding<String> {
        Binding(
            get: { store.currentText },
            set: { store.updateCurrentText($0) }
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            // Note slots bar
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(store.notes) { note in
                        let isSelected = note.id == store.currentNote?.id
                        HStack(spacing: 3) {
                            Text(note.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.55))
                                .onTapGesture {
                                    store.selectNote(note.id)
                                }

                            if store.notes.count > 1 && isSelected {
                                Button(action: { store.deleteNote(note.id) }) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.white.opacity(0.16) : Color.white.opacity(0.05))
                        )
                    }

                    if store.notes.count < 5 {
                        Button(action: { store.addNote() }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white.opacity(0.65))
                                .frame(width: 21, height: 21)
                                .background(Circle().fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .help("新建草稿便签")
                    }
                }

                Spacer()

                Button(action: { store.copyCurrentNote() }) {
                    HStack(spacing: 3) {
                        Image(systemName: store.copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(store.copiedFeedback ? "已复制" : "复制")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(store.copiedFeedback ? Color(red: 0.28, green: 0.90, blue: 0.56) : .white.opacity(0.65))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .disabled(store.currentText.isEmpty)

                if !store.currentText.isEmpty {
                    Button(action: { store.clearCurrentNote() }) {
                        Text("清空")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Editor container
            MacScratchpadEditor(
                text: textBinding,
                placeholder: "随手记下想法、命令、电话或临时草稿...\n点击这里直接输入，内容自动本地保存",
                onEditingActivated: onEditingActivated,
                onEditingEnded: onEditingEnded
            )
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
                    )
            )

            // Subtle footer bar
            HStack {
                Text("\(store.currentText.count) 字")
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.38))

                Spacer()

                Text(store.saveHint)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.38))
            }
            .padding(.horizontal, 4)
        }
    }
}
