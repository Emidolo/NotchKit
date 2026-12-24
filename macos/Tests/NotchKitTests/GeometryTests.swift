import AppKit
import CoreGraphics
import Testing
@testable import NotchKit

// Numbers measured on a 15" MacBook Air at 1920×1243.
private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1243)

@Test func notchIsTheGapBetweenTheAuxiliaryAreas() {
    let notch = NotchGeometry.notchRect(screen: screen, safeTop: 37, leftAux: 856, rightAux: 856)
    #expect(notch == CGRect(x: 856, y: 1206, width: 208, height: 37))
}

@Test func noNotchWithoutSafeAreaOrAuxiliaryAreas() {
    #expect(NotchGeometry.notchRect(screen: screen, safeTop: 0, leftAux: nil, rightAux: nil) == nil)
    #expect(NotchGeometry.notchRect(screen: screen, safeTop: 37, leftAux: nil, rightAux: nil) == nil)
}

@Test func notchFollowsAScreenThatIsNotAtTheOrigin() {
    let offset = screen.offsetBy(dx: -1920, dy: 300)
    let notch = NotchGeometry.notchRect(screen: offset, safeTop: 37, leftAux: 856, rightAux: 856)
    #expect(notch == CGRect(x: -1064, y: 1506, width: 208, height: 37))
}

@Test func expandedPanelHangsFromTheTopCentredOnTheNotch() {
    let size = CGSize(width: 600, height: 160)
    let rect = NotchGeometry.expandedRect(around: CGRect(x: 856, y: 1206, width: 208, height: 37), size: size)
    #expect(rect.midX == 960)
    #expect(rect.maxY == 1243)
    #expect(rect.size == size)
}

@Test func fullscreenVersusZoomedWindows() {
    let fullscreen = CGRect(x: 0, y: 37, width: 1920, height: 1206)
    let zoomed = CGRect(x: 0, y: 38, width: 1920, height: 1205)
    let ordinary = CGRect(x: 200, y: 100, width: 900, height: 700)
    #expect(NotchGeometry.isFullscreen(window: fullscreen, display: screen, safeTop: 37))
    #expect(!NotchGeometry.isFullscreen(window: zoomed, display: screen, safeTop: 37))
    #expect(!NotchGeometry.isFullscreen(window: ordinary, display: screen, safeTop: 37))
}

@Test func drawnTabSitsFlushOnEachEdge() {
    let size = CGSize(width: 600, height: 160)
    #expect(NotchGeometry.rect(on: .top, of: screen, size: size) == CGRect(x: 660, y: 1083, width: 600, height: 160))
    #expect(NotchGeometry.rect(on: .bottom, of: screen, size: size) == CGRect(x: 660, y: 0, width: 600, height: 160))
    #expect(NotchGeometry.rect(on: .left, of: screen, size: size) == CGRect(x: 0, y: 541.5, width: 600, height: 160))
    #expect(NotchGeometry.rect(on: .right, of: screen, size: size) == CGRect(x: 1320, y: 541.5, width: 600, height: 160))
}

@Test func sideTabsStandUpright() {
    #expect(NotchGeometry.tabSize(edge: .bottom, ears: false) == CGSize(width: 180, height: 7))
    #expect(NotchGeometry.tabSize(edge: .left, ears: false) == CGSize(width: 7, height: 180))
    #expect(NotchGeometry.tabSize(edge: .right, ears: true) == CGSize(width: 34, height: 120))
}

/// Name, size in points, and the height of the strip beside the notch (32 without one).
private let screens: [(String, CGSize, CGFloat)] = [
    ("MacBook Air 13, larger text", CGSize(width: 1280, height: 832), 32),
    ("MacBook Air 13", CGSize(width: 1470, height: 956), 32),
    ("MacBook Pro 14", CGSize(width: 1512, height: 982), 32),
    ("MacBook Pro 16", CGSize(width: 1728, height: 1117), 32),
    ("MacBook Air 15, more space", CGSize(width: 1920, height: 1243), 37),
    ("Old projector", CGSize(width: 1024, height: 768), 32),
    ("27-inch display", CGSize(width: 2560, height: 1440), 32),
    ("4K at full size", CGSize(width: 3840, height: 2160), 32),
    ("Portrait display", CGSize(width: 1080, height: 1920), 32),
]

@Test(arguments: screens) func homeSuitsTheScreen(_ name: String, _ screen: CGSize, _ strip: CGFloat) {
    let home = NotchGeometry.homeSize(screen: screen, strip: strip)
    #expect(home.width <= screen.width * 0.45, "\(name): takes too much of the width")
    #expect(home.height <= screen.height * 0.27, "\(name): takes too much of the height")
    // Four rows with their gaps, plus the padding around them.
    let scale = NotchGeometry.homeScale(screen: screen)
    #expect(strip + 24 + (4 * 33 + 3 * 3) * scale <= home.height, "\(name): four rows don't fit")
    // A notch in the middle leaves room for the back button and the tools on either side.
    #expect((home.width - 208) / 2 >= 120, "\(name): the strip is too narrow")
}

@Test(arguments: screens) func homeTextIsReadableAndFits(_ name: String, _ screen: CGSize, _ strip: CGFloat) {
    let scale = NotchGeometry.homeScale(screen: screen)
    let font = NSFont.systemFont(ofSize: HomeRow.fontSize * scale, weight: .semibold)
    #expect(font.pointSize >= 13)
    let room = HomeRow.textWidth(home: NotchGeometry.homeSize(screen: screen, strip: strip).width, scale: scale)
    for phrase in ["Copy a YouTube link to download it", "Your Mac is staying awake", "Type out what you copied"] {
        let width = (phrase as NSString).size(withAttributes: [.font: font]).width
        #expect(width <= room, "\(name): “\(phrase)” needs \(width), has \(room)")
    }
}

@Test(arguments: screens) func toolsFitTheScreen(_ name: String, _ screen: CGSize, _ strip: CGFloat) {
    for height in [160.0, 220, 300] {
        let tool = NotchGeometry.toolSize(screen: screen, strip: strip, chosenHeight: height)
        #expect(tool.width >= NotchGeometry.toolWidth && tool.width <= screen.width * 0.55, "\(name)")
        #expect(tool.height <= screen.height * 0.6, "\(name)")
    }
}

@Test(arguments: screens) func dropTilesFillTheNotch(_ name: String, _ screen: CGSize, _ strip: CGFloat) {
    let panel = NotchGeometry.homeSize(screen: screen, strip: strip)
    let below = CGRect(x: 0, y: strip + NotchGeometry.dropTitleHeight, width: panel.width, height: panel.height - strip - NotchGeometry.dropTitleHeight)
    #expect(NotchGeometry.dropTiles(0, in: panel, strip: strip).isEmpty)
    for count in 1...4 {
        let tiles = NotchGeometry.dropTiles(count, in: panel, strip: strip)
        #expect(tiles.count == count)
        #expect(tiles.allSatisfy { below.contains($0) && $0.width >= 90 && $0.height >= 60 })
        #expect(zip(tiles, tiles.dropFirst()).allSatisfy { $0.maxX < $1.minX })
    }
}

@Test func windowRoomNeverCrossesTheScreenEdge() {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    for edge in NotchGeometry.Edge.allCases {
        let shape = NotchGeometry.rect(on: edge, of: screen, size: CGSize(width: 300, height: 200))
        let window = NotchGeometry.outset(shape, on: edge, along: 20, depth: 10)
        #expect(window.contains(shape) && screen.contains(window))
        #expect(edge.isHorizontal ? window.size == CGSize(width: 340, height: 210) : window.size == CGSize(width: 310, height: 240))
    }
}

@Test func notchShapeMeetsItsEdge() {
    let room = NotchMotion.shoulder
    for edge in NotchGeometry.Edge.allCases {
        let rect = edge.isHorizontal ? CGRect(x: 0, y: 0, width: 340, height: 200) : CGRect(x: 0, y: 0, width: 200, height: 340)
        // Open, it widens into the edge and fills the room at its ends; closed, it leaves that room empty.
        #expect(NotchShape(edge: edge, radius: 24, shoulder: room).path(in: rect).boundingRect == rect)
        #expect(NotchShape(edge: edge, radius: 10, shoulder: 0).path(in: rect).boundingRect
            == rect.insetBy(dx: edge.isHorizontal ? room : 0, dy: edge.isHorizontal ? 0 : room))
        let far: CGPoint = switch edge {
        case .top: CGPoint(x: 1, y: 199)
        case .bottom: CGPoint(x: 1, y: 1)
        case .left: CGPoint(x: 199, y: 1)
        case .right: CGPoint(x: 1, y: 1)
        }
        #expect(!NotchShape(edge: edge, radius: 24, shoulder: room).path(in: rect).contains(far))
    }
}

@Test func allToolsFillTwoRows() {
    #expect(AllToolsView.rows(0).isEmpty)
    #expect(AllToolsView.rows(1) == [0..<1])
    #expect(AllToolsView.rows(8) == [0..<4, 4..<8])
    #expect(AllToolsView.rows(9) == [0..<5, 5..<9])
}
