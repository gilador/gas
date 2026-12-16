/// Where a scrolled page is; `tops` holds the top of each section that is laid out, from the top of the content.
public struct ScrollPage<ID: Hashable> {
    public let tops: [ID: Double]
    public let offset: Double
    public let viewport: Double
    public let content: Double

    public init(tops: [ID: Double], offset: Double, viewport: Double, content: Double) {
        self.tops = tops
        self.offset = offset
        self.viewport = viewport
        self.content = content
    }

    public var isAtEnd: Bool {
        content > viewport && offset + viewport >= content - 1
    }
}

/// Which section a sidebar highlights: the clicked one until the page is scrolled by hand, then the one at the top.
public struct SectionHighlight<ID: Hashable> {
    public static var topMargin: Double { 24 }

    private let sections: [ID]
    private var clicked: ID?

    public init(_ sections: [ID]) {
        self.sections = sections
    }

    public mutating func click(_ section: ID) {
        guard sections.contains(section) else { return }
        clicked = section
    }

    public mutating func scrolledByHand() {
        clicked = nil
    }

    public func current(on page: ScrollPage<ID>) -> ID? {
        if let clicked { return clicked }
        if page.isAtEnd { return sections.last }
        let line = page.offset + Self.topMargin
        return sections.last { page.tops[$0].map { $0 <= line } ?? false } ?? sections.first
    }
}
