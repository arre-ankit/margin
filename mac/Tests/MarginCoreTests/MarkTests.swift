import AppKit
import XCTest

@testable import MarginCapture

final class MarkTests: XCTestCase {
	/// The highlight has to land where it was drawn, keep dark text readable, and not shrink the picture.
	func testHighlightLandsOnTheRightSpotAtFullSize() throws {
		let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 500, bitsPerSample: 8, samplesPerPixel: 4,
			hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		NSColor.white.setFill()
		NSRect(x: 0, y: 0, width: 1000, height: 500).fill()
		NSColor.black.setFill()
		NSRect(x: 500, y: 0, width: 500, height: 500).fill()
		NSGraphicsContext.current = nil
		let png = rep.representation(using: .png, properties: [:])!
		let mark = Mark(tool: .highlight, points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.2)])
		let out = NSBitmapImageRep(data: try XCTUnwrap(Mark.flatten([mark], onto: png)))!
		XCTAssertEqual(out.pixelsWide, 1000)
		let marked = out.colorAt(x: 250, y: 100)!, plain = out.colorAt(x: 250, y: 400)!, dark = out.colorAt(x: 750, y: 100)!
		XCTAssertLessThan(marked.blueComponent, 0.5)
		XCTAssertGreaterThan(marked.redComponent, 0.9)
		XCTAssertGreaterThan(plain.blueComponent, 0.95)
		XCTAssertLessThan(dark.redComponent, 0.1)
	}
}
