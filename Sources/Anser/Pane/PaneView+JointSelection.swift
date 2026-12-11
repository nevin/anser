import AppKit
import GhosttyKit

/// One page: a mouse selection runs from the output into the input, or from the input up into
/// the output, and ⌘C copies both parts as one text (output first, as on the page).
///
/// The two parts stay where they live: the terminal keeps its own selection (ending at the last
/// row above the input), the input its own (starting at its first character).
extension PaneView {
    /// The input is showing on the page, below the output.
    var jointSelectionPossible: Bool {
        documentMode && editorUsable && !showRunning && !bar.isHidden && !card.isHidden && surfaceView.surface != nil
    }

    /// The line between output and input, in pane coordinates: the input card's top.
    var inputTopInPane: CGFloat { convert(card.bounds, from: card).maxY }

    /// The end of the output, in the terminal's own coordinates (from its top): the right edge
    /// of the last row fully above the input.
    private var outputEndPoint: NSPoint? {
        let sv = surfaceView
        let scale = window?.backingScaleFactor ?? 2
        let cellH = sv.cellSize.height / scale
        guard cellH > 0 else { return nil }
        let top = sv.convert(NSPoint(x: 0, y: inputTopInPane), from: self).y
        let fromTop = sv.bounds.height - top
        let row = Int((fromTop / cellH).rounded(.down)) - 1
        guard row >= 0 else { return nil }
        return NSPoint(x: sv.bounds.width - 1, y: (CGFloat(row) + 0.5) * cellH)
    }

    private func sendTerminalPos(_ fromTop: NSPoint, _ flags: NSEvent.ModifierFlags) {
        guard let s = surfaceView.surface else { return }
        ghostty_surface_mouse_pos(s, fromTop.x, fromTop.y, TerminalSurfaceView.mods(flags))
    }

    private func setInputSelection(_ r: NSRange) {
        jointAdjusting = true
        editor.setSelectedRange(r, affinity: .downstream, stillSelecting: false)
        jointAdjusting = false
    }

    // MARK: Output → input

    /// A mouse press in the output: any joint selection is over.
    func outputMouseDown() {
        guard jointSelection else { return }
        jointSelection = false
        let end = (editor.string as NSString).length
        setInputSelection(NSRange(location: end, length: 0))
    }

    /// A drag that started in the output. Over the input, the terminal's selection stops at the
    /// end of the output and the input is selected from its start to the pointer. Returns true
    /// when it handled the drag (the terminal must not get the pointer's own position).
    func dragFromOutput(_ event: NSEvent) -> Bool {
        guard jointSelectionPossible else { return false }
        let p = convert(event.locationInWindow, from: nil)
        if p.y < inputTopInPane, let end = outputEndPoint {
            sendTerminalPos(end, event.modifierFlags)
            let ns = editor.string as NSString
            let idx = ns.length == 0 ? 0 : min(ns.length, editor.characterIndexForInsertion(at: editor.convert(event.locationInWindow, from: nil)))
            setInputSelection(NSRange(location: 0, length: idx))
            jointSelection = idx > 0
            return true
        }
        if jointSelection {
            jointSelection = false
            setInputSelection(NSRange(location: (editor.string as NSString).length, length: 0))
        }
        return false
    }

    // MARK: Input → output

    /// A plain click or drag in the input (one page). Tracks the mouse itself so a drag can
    /// carry on above the input into the output.
    func trackInputMouse(from down: NSEvent) {
        guard let window else { return }
        if window.firstResponder !== editor { window.makeFirstResponder(editor) }
        jointSelection = false
        let anchor = editor.characterIndexForInsertion(at: editor.convert(down.locationInWindow, from: nil))
        editor.setSelectedRange(NSRange(location: anchor, length: 0), affinity: .downstream, stillSelecting: true)
        var inOutput = false
        var endPoint: NSPoint?
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(e.locationInWindow, from: nil)
            let up = e.type == .leftMouseUp
            if jointSelectionPossible, p.y >= inputTopInPane, p.y <= bounds.height, let end = endPoint ?? outputEndPoint {
                // Above the input: the output from the pointer to its end, and the input up to the anchor.
                if !inOutput, let s = surfaceView.surface {
                    endPoint = end
                    sendTerminalPos(end, e.modifierFlags)
                    _ = ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, TerminalSurfaceView.mods([]))
                    inOutput = true
                }
                let tp = surfaceView.convert(e.locationInWindow, from: nil)
                sendTerminalPos(NSPoint(x: tp.x, y: surfaceView.bounds.height - tp.y), e.modifierFlags)
                setInputSelection(NSRange(location: 0, length: anchor))
                jointSelection = true
            } else {
                if inOutput, let end = endPoint {
                    // Back in the input: shrink the output's part to nothing.
                    sendTerminalPos(end, e.modifierFlags)
                }
                jointSelection = false
                let idx = editor.characterIndexForInsertion(at: editor.convert(e.locationInWindow, from: nil))
                let r = NSRange(location: min(anchor, idx), length: abs(idx - anchor))
                editor.setSelectedRange(r, affinity: .downstream, stillSelecting: !up)
            }
            if up {
                if inOutput, let s = surfaceView.surface {
                    _ = ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, TerminalSurfaceView.mods([]))
                }
                break
            }
        }
    }

    // MARK: Copy

    /// The joint selection's text: the output part, a line break, the input part.
    func jointSelectionText() -> String? {
        let r = editor.selectedRange()
        guard jointSelection, r.length > 0 else { return nil }
        let input = (editor.string as NSString).substring(with: r)
        var output = surfaceView.hasSelection ? (surfaceView.selectionText() ?? "") : ""
        while let last = output.last, last.isWhitespace { output.removeLast() }
        return output.isEmpty ? input : output + "\n" + input
    }

    /// ⌘C with a joint selection: copies both parts. False when there is none.
    func copyJointSelection() -> Bool {
        guard let text = jointSelectionText() else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        return true
    }
}
