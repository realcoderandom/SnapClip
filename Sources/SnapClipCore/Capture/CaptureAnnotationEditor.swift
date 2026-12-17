import CoreGraphics
import Foundation
import Observation

public struct CaptureLabelDraft: Identifiable, Equatable {
    public let id: UUID
    public let isNumber: Bool
    public var text: String
    public var style: CaptureMarkupStyle
    let origin: CGPoint
    let fixedWidth: CGFloat?
    let crop: CGRect

    public var frame: CGRect {
        let width = min(crop.width, max(style.fontSize + 10, fixedWidth ?? max(96, crop.maxX - origin.x)))
        var size = CaptureTextLayout.size(of: text, style: style, maxWidth: width)
        if fixedWidth != nil { size.width = width }
        else { size.width = min(width, max(64, size.width + 12)) }
        size.height = min(crop.height, size.height)
        return CGRect(x: max(crop.minX, min(origin.x, crop.maxX - size.width)),
                      y: max(crop.minY, min(origin.y, crop.maxY - size.height)),
                      width: size.width, height: size.height)
    }
}

@MainActor
@Observable
public final class CaptureAnnotationEditor {
    private struct Frame: Equatable {
        var items: [CaptureAnnotation] = []
        var nextNumber = 1
    }

    private struct Transform {
        let frame: Frame
        let box: CGRect
        let handle: CaptureMarkupHandle?
    }

    private var frame = Frame()
    private var past: [Frame] = []
    private var future: [Frame] = []
    @ObservationIgnored private var transform: Transform?
    @ObservationIgnored public var onEditingChanged: ((Bool) -> Void)?
    public private(set) var selected: Set<UUID> = []
    public private(set) var paths: [UUID: CaptureStrokeGeometry] = [:]
    public private(set) var input: CaptureLabelDraft?
    public var items: [CaptureAnnotation] { frame.items }
    public var nextNumber: Int { frame.nextNumber }
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var hasSelection: Bool { !selected.isEmpty }
    public var selection: [CaptureAnnotation] { items.filter { selected.contains($0.groupID) } }
    public var selectedItem: CaptureAnnotation? {
        guard selected.count == 1, let id = selected.first else { return nil }
        return items.first { $0.groupID == id }
    }

    public var selectedBounds: CGRect {
        selection.reduce(.null) { $0.union($1.bounds) }
    }

    public var controls: [CaptureMarkupControl] {
        guard hasSelection else { return [] }
        let group = selection
        if group.count == 1, let only = group.first { return only.controls }
        return CaptureAnnotation.resizeControls(in: selectedBounds)
    }

    public func control(at point: CGPoint) -> CaptureMarkupHandle? {
        controls.first { hypot(point.x - $0.point.x, point.y - $0.point.y) <= 7 }?.handle
    }

    public func hit(at point: CGPoint) -> CaptureAnnotation? {
        items.last { $0.contains(point, path: paths[$0.id]) }
    }

    func reset() {
        finishInput(commit: false)
        transform = nil
        frame = Frame()
        selected.removeAll()
        paths.removeAll()
        past.removeAll()
        future.removeAll()
    }

    private func install(_ value: Frame) {
        let old = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var rebuilt: [UUID: CaptureStrokeGeometry] = [:]
        for item in value.items where item.strokePoints != nil {
            rebuilt[item.id] = old[item.id] == item ? paths[item.id] : item.strokeGeometry()
        }
        paths = rebuilt
        frame = value
        if hasSelection { selected.formIntersection(value.items.map(\.groupID)) }
    }

    // Copy-on-write snapshots share unchanged strokes. One gesture records one frame.
    private func record(_ previous: Frame) {
        guard frame != previous else { return }
        past.append(previous)
        if past.count > 128 { past.removeFirst() }
        future.removeAll()
    }

    private func change(_ body: (inout Frame) -> Void) {
        guard transform == nil else { return }
        let previous = frame
        var next = frame
        body(&next)
        guard next != previous else { return }
        install(next)
        record(previous)
    }

    func add(_ newItems: [CaptureAnnotation], paths: [UUID: CaptureStrokeGeometry]) {
        let previous = frame
        frame.items.append(contentsOf: newItems)
        if newItems.first?.tool == .number { frame.nextNumber = min(9999, nextNumber + 1) }
        for (id, path) in paths { self.paths[id] = path.committed }
        record(previous)
    }

    @discardableResult
    public func undo() -> Bool {
        guard transform == nil, input == nil, let previous = past.popLast() else { return false }
        future.append(frame)
        install(previous)
        return true
    }

    public func redo() {
        guard transform == nil, input == nil, let next = future.popLast() else { return }
        past.append(frame)
        install(next)
    }

    public func deselect() { selected.removeAll() }

    public func selectAll() {
        guard input == nil, transform == nil else { return }
        selected = Set(items.map(\.groupID))
    }

    public func deleteSelected() {
        guard hasSelection, input == nil else { return }
        change { value in value.items.removeAll { selected.contains($0.groupID) } }
    }

    public func clear() {
        guard input == nil else { return }
        change { $0 = Frame() }
    }

    public func reorder(front: Bool) {
        guard hasSelection, input == nil else { return }
        let moving = selection
        change { value in
            value.items.removeAll { selected.contains($0.groupID) }
            value.items.insert(contentsOf: moving, at: front ? value.items.count : 0)
        }
    }

    private func translated(_ box: CGRect, by delta: CGSize, in crop: CGRect) -> CGRect {
        func clamp(_ distance: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            // A crop can already cut through a mark. Never jump on mouse down.
            max(min(low, 0), min(max(high, 0), distance))
        }
        return box.offsetBy(dx: clamp(delta.width, crop.minX - box.minX, crop.maxX - box.maxX),
                            dy: clamp(delta.height, crop.minY - box.minY, crop.maxY - box.maxY))
    }

    public func duplicate(in crop: CGRect) {
        guard hasSelection, input == nil, transform == nil else { return }
        let groups = Dictionary(uniqueKeysWithValues: selected.map { ($0, UUID()) })
        let box = selectedBounds
        let dx: CGFloat = box.maxX + 12 < crop.maxX ? 12 : -12
        let dy: CGFloat = box.maxY + 12 < crop.maxY ? 12 : -12
        let target = translated(box, by: CGSize(width: dx, height: dy), in: crop)
        let copies = selection.map { source in
            var item = CaptureAnnotation(groupID: groups[source.groupID], kind: source.kind)
            item.transform(from: box, to: target)
            return item
        }
        change { $0.items.append(contentsOf: copies) }
        selected = Set(groups.values)
    }

    public func nudge(dx: CGFloat, dy: CGFloat, in crop: CGRect) {
        guard hasSelection, input == nil else { return }
        let box = selectedBounds
        let target = translated(box, by: CGSize(width: dx, height: dy), in: crop)
        changeSelected { $0.transform(from: box, to: target) }
    }

    private func changeSelected(_ edit: (inout CaptureAnnotation) -> Void) {
        change { frame in
            for i in frame.items.indices where selected.contains(frame.items[i].groupID) {
                edit(&frame.items[i])
            }
        }
    }

    func updateStyle(in crop: CGRect, _ edit: (inout CaptureMarkupStyle) -> Void) {
        if input != nil {
            edit(&input!.style)
            return
        }
        changeSelected { item in
            let old = item.style
            edit(&item.style)
            if case .text(let rect, let text) = item.geometry,
               old.fontSize != item.style.fontSize || old.bold != item.style.bold || old.italic != item.style.italic {
                let layout = CaptureLabelDraft(id: item.id, isNumber: false, text: text, style: item.style,
                                               origin: rect.origin, fixedWidth: rect.width, crop: crop)
                item.geometry = .text(layout.frame, text)
            }
        }
    }

    public func setNumber(_ number: Int) {
        let number = min(9999, max(1, number))
        if case .number(let center, _, let tip) = selectedItem?.geometry {
            changeSelected { $0.geometry = .number(center: center, value: number, tip: tip) }
        } else {
            change { $0.nextNumber = number }
        }
    }

    /// Toggling a group never initiates a drag of the remaining groups.
    func beginTransform(at point: CGPoint, extending: Bool) -> Bool {
        let handle = control(at: point)
        if handle == nil, let hit = hit(at: point) {
            if extending {
                selected.formSymmetricDifference([hit.groupID])
                if !selected.contains(hit.groupID) { return true }
            } else if !selected.contains(hit.groupID) {
                selected = [hit.groupID]
            }
        } else if handle == nil && (!hasSelection || !selectedBounds.contains(point) || controls.count == 2) {
            if extending { return hasSelection }
            deselect()
            return false
        }
        transform = Transform(frame: frame, box: selectedBounds, handle: handle)
        return true
    }

    func updateTransform(start: CGPoint, point: CGPoint, crop: CGRect, shift: Bool) {
        guard let drag = transform else { return }
        guard start != point else {
            if frame != drag.frame { install(drag.frame) }
            return
        }
        let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
        let box = drag.box
        var next = drag.frame
        let target: CGRect
        switch drag.handle {
        case .resize(let handle):
            var x = handle.anchorPoint(in: box).x + delta.width
            var y = handle.anchorPoint(in: box).y + delta.height
            if shift, (handle.affectsLeft || handle.affectsRight), (handle.affectsTop || handle.affectsBottom) {
                let anchor = CGPoint(x: handle.affectsLeft ? box.maxX : box.minX, y: handle.affectsTop ? box.maxY : box.minY)
                let snapped = CaptureAnnotation.constrained(CGPoint(x: x, y: y), from: anchor, in: crop, square: true)
                x = snapped.x
                y = snapped.y
            }
            let left = handle.affectsLeft ? min(box.maxX - 6, max(crop.minX, x)) : box.minX
            let right = handle.affectsRight ? max(box.minX + 6, min(crop.maxX, x)) : box.maxX
            let top = handle.affectsTop ? min(box.maxY - 6, max(crop.minY, y)) : box.minY
            let bottom = handle.affectsBottom ? max(box.minY + 6, min(crop.maxY, y)) : box.maxY
            target = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        case .start, .end:
            guard let handle = drag.handle,
                  let index = next.items.firstIndex(where: { selected.contains($0.groupID) }),
                  let endpoint = next.items[index].controls.first(where: { $0.handle == handle })?.point else { return }
            let p = CGPoint(x: min(crop.maxX, max(crop.minX, endpoint.x + delta.width)),
                            y: min(crop.maxY, max(crop.minY, endpoint.y + delta.height)))
            next.items[index].adjustEndpoint(handle, to: p, in: crop, snap: shift)
            if next.items[index].hasVisibleGeometry, next != frame { install(next) }
            return
        case nil: target = translated(box, by: delta, in: crop)
        }
        for i in next.items.indices where selected.contains(next.items[i].groupID) {
            next.items[i].transform(from: box, to: target)
        }
        if frame != next { install(next) }
    }

    func endTransform(cancel: Bool) {
        guard let drag = transform else { return }
        transform = nil
        if cancel { install(drag.frame) } else { record(drag.frame) }
    }

    func beginInput(for item: CaptureAnnotation, crop: CGRect, automaticWidth: Bool = false) {
        let draft: CaptureLabelDraft
        switch item.geometry {
        case .text(let rect, let text):
            draft = CaptureLabelDraft(id: item.id, isNumber: false, text: text, style: item.style,
                                      origin: rect.origin, fixedWidth: automaticWidth ? nil : max(36, rect.width), crop: crop)
        case .number(let center, let value, _):
            draft = CaptureLabelDraft(id: item.id, isNumber: true, text: item.style.numberStyle.label(value), style: item.style,
                                      origin: CGPoint(x: center.x - 34, y: center.y - 17), fixedWidth: 78, crop: crop)
        default: return
        }
        deselect()
        input = draft
        onEditingChanged?(true)
    }

    public func type(_ string: String) {
        guard input?.text != string else { return }
        input?.text = string
    }

    public func finishInput(commit: Bool) {
        guard let draft = input else { return }
        input = nil
        defer { onEditingChanged?(false) }
        guard commit, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if draft.isNumber {
            guard let number = draft.style.numberStyle.value(for: draft.text) else { return }
            change { value in
                guard let i = value.items.firstIndex(where: { $0.id == draft.id }),
                      case .number(let center, _, let tip) = value.items[i].geometry else { return }
                value.items[i].geometry = .number(center: center, value: number, tip: tip)
                value.items[i].style = draft.style
            }
        } else {
            let kind = CaptureAnnotation.Kind(.text(draft.frame, draft.text), style: draft.style)
            change { value in
                if let i = value.items.firstIndex(where: { $0.id == draft.id }) {
                    value.items[i].kind = kind
                } else {
                    value.items.append(CaptureAnnotation(id: draft.id, kind: kind))
                }
            }
        }
        if let saved = items.first(where: { $0.id == draft.id }) { selected = [saved.groupID] }
    }
}
