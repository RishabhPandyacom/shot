import AppKit
import Combine

struct EditorState {
    var base: BaseImages
    var annotations: [Annotation]
}

/// Single source of truth for the editor: tool, style, annotations and history.
final class EditorModel: ObservableObject {
    @Published var tool: ToolKind = .arrow
    @Published private(set) var color: RGBA = Theme.palette[0]
    @Published private(set) var lineWidth: CGFloat = 4
    @Published private(set) var arrowDouble = false
    @Published private(set) var filled = false
    @Published var beautify = BeautifySettings()
    @Published private(set) var annotations: [Annotation] = []
    @Published var selectedID: UUID?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var toast: String?
    @Published var cropDraft: CGRect?
    @Published private(set) var base: BaseImages

    /// Fired after every committed change (not during a drag).
    var onCommit: (() -> Void)?

    private var history: [EditorState]
    private var cursor = 0
    private var toastWork: DispatchWorkItem?

    init(base: BaseImages) {
        self.base = base
        self.history = [EditorState(base: base, annotations: [])]
        base.prepareInBackground()
    }

    var selected: Annotation? {
        guard let selectedID else { return nil }
        return annotations.first { $0.id == selectedID }
    }

    /// The kind whose options the option bar should show.
    var activeKind: ToolKind { selected?.kind ?? tool }

    func annotation(_ id: UUID) -> Annotation? { annotations.first { $0.id == id } }

    // MARK: Mutation

    func add(_ a: Annotation) {
        var a = a
        if a.kind == .arrow { a.arrowDouble = arrowDouble }
        if a.kind == .rect || a.kind == .ellipse { a.filled = filled }
        annotations.append(a)
        selectedID = a.id
    }

    func mutate(_ id: UUID, _ change: (inout Annotation) -> Void) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        change(&annotations[i])
    }

    func remove(_ id: UUID) {
        annotations.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        remove(id)
        checkpoint()
    }

    var nextStepNumber: Int {
        (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
    }

    func setColor(_ c: RGBA) {
        color = c
        guard let a = selected, a.kind.usesColor else { return }
        mutate(a.id) { $0.color = c }
        checkpoint()
    }

    func setLineWidth(_ w: CGFloat) {
        lineWidth = w
        guard let a = selected, a.kind.usesSize else { return }
        mutate(a.id) { $0.lineWidth = w }
        checkpoint()
    }

    func setArrowDouble(_ on: Bool) {
        arrowDouble = on
        guard let a = selected, a.kind == .arrow else { return }
        mutate(a.id) { $0.arrowDouble = on }
        checkpoint()
    }

    func setFilled(_ on: Bool) {
        filled = on
        guard let a = selected, a.kind == .rect || a.kind == .ellipse else { return }
        mutate(a.id) { $0.filled = on }
        checkpoint()
    }

    // MARK: History

    func checkpoint() {
        let current = history[cursor]
        guard annotations != current.annotations || base !== current.base else { return }
        history.removeSubrange((cursor + 1)..<history.count)
        history.append(EditorState(base: base, annotations: annotations))
        if history.count > 200 { history.removeFirst() } else { cursor += 1 }
        refreshFlags()
        onCommit?()
    }

    func undo() {
        guard cursor > 0 else { return }
        cursor -= 1
        restore()
    }

    func redo() {
        guard cursor < history.count - 1 else { return }
        cursor += 1
        restore()
    }

    private func restore() {
        let s = history[cursor]
        base = s.base
        annotations = s.annotations
        selectedID = nil
        cropDraft = nil
        refreshFlags()
        onCommit?()
    }

    private func refreshFlags() {
        canUndo = cursor > 0
        canRedo = cursor < history.count - 1
    }

    // MARK: Crop

    func applyCrop() {
        guard let r = cropDraft, let cropped = base.cropped(toPoints: r) else { cropDraft = nil; return }
        cropped.prepareInBackground()
        let d = CGSize(width: -r.minX.rounded(), height: -r.minY.rounded())
        base = cropped
        annotations = annotations.map { $0.translated(by: d) }
        cropDraft = nil
        selectedID = nil
        checkpoint()
    }

    // MARK: Toast

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: Output

    /// Base plus annotations, at full pixel resolution.
    func flattened() -> CGImage {
        Exporter.flatten(base: base, annotations: annotations)
    }

    /// What actually reaches the clipboard or disk: flattened, framed, optionally downscaled.
    func output(downscale: Bool) -> (image: CGImage, scale: CGFloat) {
        var image = flattened()
        var scale = base.scale
        image = Beautify.compose(image, scale: scale, settings: beautify)
        if downscale, scale > 1 {
            image = Beautify.downscaled(image, by: scale)
            scale = 1
        }
        return (image, scale)
    }
}
