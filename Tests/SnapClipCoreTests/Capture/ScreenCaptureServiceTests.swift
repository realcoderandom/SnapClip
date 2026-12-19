import CoreGraphics
import Foundation
import Testing
@testable import SnapClipCore

@Suite("ScreenCaptureService")
struct ScreenCaptureServiceTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @Test("HUD pixel dimensions match crops at fractional and clipped edges")
    func selectionPixelRectMatchesCrop() throws {
        let image = try makeImage(width: 300, height: 200)
        let view = CGSize(width: 200, height: 100)
        let cases = [
            (CGRect(x: 20.4, y: 10.5, width: 10.3, height: 12.9), CGRect(x: 30, y: 21, width: 17, height: 26)),
            (CGRect(x: -4.25, y: -2.25, width: 20.5, height: 20.375), CGRect(x: 0, y: 0, width: 25, height: 37)),
            (CGRect(x: 180.5, y: 92.25, width: 100, height: 40), CGRect(x: 270, y: 184, width: 30, height: 16))
        ]
        for (rect, expected) in cases {
            let pixels = ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: rect, viewSize: view)
            #expect(pixels == expected)
            let crop = try ScreenCaptureService().crop(displayImage: image, selectionRectInView: rect, viewSize: view)
            #expect(crop.width == Int(expected.width))
            #expect(crop.height == Int(expected.height))
        }
    }

    @Test("Empty intersections, invalid dimensions and non-finite selections cannot be exported")
    func invalidSelections() throws {
        let image = try makeImage(width: 200, height: 200)
        let view = CGSize(width: 100, height: 100)
        for rect in [
            CGRect(x: -10, y: 5, width: 10, height: 8),
            CGRect(x: 20, y: 101, width: 10, height: 8),
            CGRect(x: 10, y: 10, width: -5, height: 8),
            CGRect.infinite,
            CGRect(x: CGFloat.nan, y: 10, width: 5, height: 8)
        ] {
            #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: rect, viewSize: view) == nil)
            #expect(throws: ScreenCaptureError.invalidSelection) {
                try ScreenCaptureService().crop(displayImage: image, selectionRectInView: rect, viewSize: view)
            }
        }
        // For this scale, 102 * (105 / 102) rounds just below 105. There is still no overlap.
        let fractionalScaleImage = try makeImage(width: 105, height: 105)
        let outside = ScreenCaptureService.pixelRect(
            displayImage: fractionalScaleImage,
            selectionRectInView: CGRect(x: 102, y: 4, width: 12, height: 12),
            viewSize: CGSize(width: 102, height: 102)
        )
        #expect(outside == nil)
        let liveDrag = CGRect(x: 0, y: 0, width: 2, height: 4)
        #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: liveDrag, viewSize: .zero) == nil)
        #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: liveDrag, viewSize: view)?.width == 4)
        #expect(throws: ScreenCaptureError.invalidSelection) {
            try ScreenCaptureService().crop(displayImage: image, selectionRectInView: liveDrag, viewSize: view)
        }
    }

    @Test("SnapClip floating panels and settings are selectable above other apps on the target display")
    func snapClipWindowSelection() throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let display = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let panel = CGRect(x: -1200, y: 200, width: 720, height: 500)
        let settings = CGRect(x: -600, y: 300, width: 500, height: 500)
        func window(_ id: CGWindowID, _ level: CGWindowLevelKey, _ frame: CGRect, owner: pid_t) -> [String: Any] {
            [
                kCGWindowNumber as String: id,
                kCGWindowOwnerName as String: owner == pid ? "SnapClip" : "Editor",
                kCGWindowOwnerPID as String: owner,
                kCGWindowLayer as String: Int(CGWindowLevelForKey(level)),
                kCGWindowBounds as String: frame.dictionaryRepresentation
            ]
        }
        let menu = CGRect(x: -590, y: 320, width: 180, height: 200)
        let submenu = CGRect(x: -415, y: 360, width: 110, height: 80)
        let entries = [
            window(7, .popUpMenuWindow, display, owner: pid + 1),
            window(8, .popUpMenuWindow, submenu, owner: pid),
            window(1, .popUpMenuWindow, menu, owner: pid),
            window(2, .statusWindow, display, owner: pid),
            window(3, .floatingWindow, display, owner: pid + 1),
            window(4, .floatingWindow, panel, owner: pid),
            window(5, .normalWindow, settings, owner: pid),
            window(6, .normalWindow, display, owner: pid + 1)
        ]
        let windows = ScreenCaptureService.captureWindows(from: entries, in: display)
        #expect(windows.map(\.id) == [4, 5, 6])
        let snapshot = DisplayCaptureSnapshot(
            image: try makeImage(width: 1440, height: 900), displayFrame: display, windows: windows
        )
        let overlap = CGPoint(x: 900, y: 300)
        #expect(snapshot.topWindow(at: overlap)?.id == 4)
        #expect(snapshot.topWindow(at: overlap)?.frameInDisplay == CGRect(x: 240, y: 100, width: 720, height: 500))
        #expect(snapshot.topWindow(at: CGPoint(x: 1200, y: 300))?.id == 5)
        #expect(snapshot.topWindow(at: CGPoint(x: 20, y: 20))?.id == 6)

        let tracked = ScreenCaptureService.captureWindows(from: entries, in: display, includingMenus: true)
        #expect(tracked.map(\.id) == [8, 1, 4, 5, 6])
        let withMenu = DisplayCaptureSnapshot(image: snapshot.image, displayFrame: display, windows: tracked)
        #expect(withMenu.topWindow(at: overlap)?.id == 1)
        #expect(withMenu.topWindow(at: CGPoint(x: 1028, y: 300))?.id == 8)
        #expect(withMenu.topWindow(at: CGPoint(x: 500, y: 300))?.id == 4)
        let excluded = ScreenCaptureService.captureWindows(
            from: entries, in: display, excludingWindowIDs: [1, 8], includingMenus: true
        )
        #expect(excluded == windows)

        // A panel just dismissed by a menu action may still be in the compositor's list.
        let dismissed = ScreenCaptureService.captureWindows(from: entries, in: display, excludingWindowIDs: [4])
        #expect(dismissed.map(\.id) == [5, 6])
        let external = ScreenCaptureService.captureWindows(from: entries, in: display, excludingPID: pid)
        let behindPanel = DisplayCaptureSnapshot(image: snapshot.image, displayFrame: display, windows: external)
        #expect(behindPanel.topWindow(at: overlap)?.id == 6)
        #expect(behindPanel.topWindow(at: CGPoint(x: 1500, y: 300)) == nil)
    }
}
