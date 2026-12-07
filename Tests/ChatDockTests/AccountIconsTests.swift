import AppKit
import XCTest
@testable import ChatDock

final class AccountIconsTests: XCTestCase {
    /// 128 px PNG, transparent except an opaque red square of `box` px at (`origin`, `origin`).
    private func png(box: Int, origin: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: 128, height: 128).fill()
        NSColor.red.setFill()
        NSRect(x: origin, y: origin, width: box, height: box).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func alpha(_ data: Data, x: Int, y: Int) -> CGFloat {
        NSBitmapImageRep(data: data)!.colorAt(x: x, y: y)!.alphaComponent
    }

    func testSmallLogoOnTransparentCanvasIsEnlargedToFill() throws {
        let small = png(box: 34, origin: 47)
        XCTAssertEqual(alpha(small, x: 4, y: 4), 0)
        let fixed = try XCTUnwrap(AccountIcons.trimmed(small))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: fixed))
        XCTAssertEqual(rep.pixelsWide, 128)
        XCTAssertEqual(rep.pixelsHigh, 128)
        for (x, y) in [(2, 2), (125, 2), (2, 125), (125, 125), (64, 64)] {
            XCTAssertGreaterThan(alpha(fixed, x: x, y: y), 0.9, "pixel \(x),\(y) is covered by the logo")
        }
    }

    func testPicturesThatAlreadyFillAreLeftAlone() {
        XCTAssertNil(AccountIcons.trimmed(png(box: 128, origin: 0)))
        XCTAssertNil(AccountIcons.trimmed(png(box: 120, origin: 4)))
        XCTAssertNil(AccountIcons.trimmed(png(box: 0, origin: 0)), "fully transparent stays as is")
    }

    func testNormalizedTrimsMargins() throws {
        let out = try XCTUnwrap(AccountIcons.normalized(png(box: 34, origin: 47)))
        XCTAssertGreaterThan(alpha(out, x: 2, y: 2), 0.9)
    }
}
