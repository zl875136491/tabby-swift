import Foundation

public enum SplitOrientation: String, Codable, Equatable, Sendable {
    case horizontal // side-by-side (left | right)
    case vertical   // stacked (top / bottom)
}

public enum SplitDirection: String, Codable, Sendable {
    case left
    case right
    case top
    case bottom
}

public indirect enum SplitNode: Identifiable, Equatable, Sendable {
    case leaf(paneID: UUID)
    case split(id: UUID, orientation: SplitOrientation, ratio: Double, first: SplitNode, second: SplitNode)

    public var id: UUID {
        switch self {
        case .leaf(let paneID): return paneID
        case .split(let id, _, _, _, _): return id
        }
    }

    public var allPaneIDs: [UUID] {
        switch self {
        case .leaf(let paneID):
            return [paneID]
        case .split(_, _, _, let first, let second):
            return first.allPaneIDs + second.allPaneIDs
        }
    }

    public var paneCount: Int {
        allPaneIDs.count
    }

    public func splitting(paneID targetID: UUID, direction: SplitDirection, newPaneID: UUID) -> SplitNode {
        switch self {
        case .leaf(let id):
            guard id == targetID else { return self }
            let orientation: SplitOrientation = (direction == .left || direction == .right) ? .horizontal : .vertical
            let newLeaf = SplitNode.leaf(paneID: newPaneID)
            switch direction {
            case .right, .bottom:
                return .split(id: UUID(), orientation: orientation, ratio: 0.5, first: self, second: newLeaf)
            case .left, .top:
                return .split(id: UUID(), orientation: orientation, ratio: 0.5, first: newLeaf, second: self)
            }

        case .split(let id, let orientation, let ratio, let first, let second):
            return .split(
                id: id,
                orientation: orientation,
                ratio: ratio,
                first: first.splitting(paneID: targetID, direction: direction, newPaneID: newPaneID),
                second: second.splitting(paneID: targetID, direction: direction, newPaneID: newPaneID)
            )
        }
    }

    public func removing(paneID targetID: UUID) -> SplitNode? {
        switch self {
        case .leaf(let id):
            return id == targetID ? nil : self
        case .split(let id, let orientation, let ratio, let first, let second):
            let newFirst = first.removing(paneID: targetID)
            let newSecond = second.removing(paneID: targetID)
            switch (newFirst, newSecond) {
            case (nil, nil): return nil
            case (let f?, nil): return f
            case (nil, let s?): return s
            case (let f?, let s?):
                return .split(id: id, orientation: orientation, ratio: ratio, first: f, second: s)
            }
        }
    }

    public func updatingRatio(splitID targetID: UUID, ratio newRatio: Double) -> SplitNode {
        let clamped = max(0.1, min(0.9, newRatio))
        switch self {
        case .leaf:
            return self
        case .split(let id, let orientation, let ratio, let first, let second):
            if id == targetID {
                return .split(id: id, orientation: orientation, ratio: clamped, first: first, second: second)
            }
            return .split(
                id: id,
                orientation: orientation,
                ratio: ratio,
                first: first.updatingRatio(splitID: targetID, ratio: clamped),
                second: second.updatingRatio(splitID: targetID, ratio: clamped)
            )
        }
    }

    public func equalized() -> SplitNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let orientation, _, let first, let second):
            return .split(id: id, orientation: orientation, ratio: 0.5, first: first.equalized(), second: second.equalized())
        }
    }

    public struct PaneRect: Sendable {
        public let paneID: UUID
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public var centerX: Double { x + width / 2.0 }
        public var centerY: Double { y + height / 2.0 }
    }

    public func layoutRects(x: Double = 0, y: Double = 0, width: Double = 1, height: Double = 1) -> [PaneRect] {
        switch self {
        case .leaf(let paneID):
            return [PaneRect(paneID: paneID, x: x, y: y, width: width, height: height)]
        case .split(_, let orientation, let ratio, let first, let second):
            switch orientation {
            case .horizontal:
                let w1 = width * ratio
                let w2 = width - w1
                return first.layoutRects(x: x, y: y, width: w1, height: height)
                    + second.layoutRects(x: x + w1, y: y, width: w2, height: height)
            case .vertical:
                let h1 = height * ratio
                let h2 = height - h1
                return first.layoutRects(x: x, y: y, width: width, height: h1)
                    + second.layoutRects(x: x, y: y + h1, width: width, height: h2)
            }
        }
    }

    /// Spatial navigation matching Tabby's pane-nav-* commands
    public func neighbor(of paneID: UUID, direction: SplitDirection) -> UUID? {
        let rects = layoutRects()
        guard let current = rects.first(where: { $0.paneID == paneID }) else { return nil }
        let candidates = rects.filter { candidate in
            guard candidate.paneID != paneID else { return false }
            switch direction {
            case .left:
                return candidate.x + candidate.width <= current.x + 0.001
            case .right:
                return candidate.x >= current.x + current.width - 0.001
            case .top:
                return candidate.y + candidate.height <= current.y + 0.001
            case .bottom:
                return candidate.y >= current.y + current.height - 0.001
            }
        }
        return candidates.min { a, b in
            let da = hypot(a.centerX - current.centerX, a.centerY - current.centerY)
            let db = hypot(b.centerX - current.centerX, b.centerY - current.centerY)
            return da < db
        }?.paneID
    }
}
