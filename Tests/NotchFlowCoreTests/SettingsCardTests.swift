import AppKit
import SwiftUI
import XCTest
@testable import NotchFlowApp

final class SettingsCardTests: XCTestCase {
    @MainActor
    func testSelectedOptionStaysInsideCardCorners() async throws {
        for scheme in [ColorScheme.dark, .light] {
            for scale in [1, 2] {
                for selection in 0..<3 {
                    let card = SettingsCardGroup {
                        ForEach(0..<3, id: \.self) { index in
                            if index > 0 { SettingsRowDivider() }
                            SelectableOptionRow(
                                title: "Option \(index)", subtitle: "Description",
                                selected: index == selection, accent: .blue, onSelect: {}
                            )
                        }
                    }
                    .frame(width: 320)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = CGFloat(scale)
                    let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    let width = image.pixelsWide, height = image.pixelsHigh
                    let context = "\(scheme), \(scale)×, row \(selection)"
                    for x in [scale, width - 1 - scale] {
                        for y in [scale, height - 1 - scale] {
                            let color = try XCTUnwrap(image.colorAt(x: x, y: y))
                            XCTAssertEqual(color.alphaComponent, 0, accuracy: 0.005, context)
                        }
                        // The selected fill must still reach both straight edges.
                        let edges = try [height / 6, height / 2, 5 * height / 6].map { y in
                            try XCTUnwrap(image.colorAt(x: x, y: y)).alphaComponent
                        }
                        let base = try XCTUnwrap(edges.min())
                        XCTAssertGreaterThan(base, 0, context)
                        XCTAssertEqual(edges.filter { $0 > base + 0.01 }.count, 1, context)
                    }
                }
            }
        }
    }

    @MainActor
    func testStackedRowsMeetWithoutInteriorRoundedCorners() async throws {
        let card = SettingsCardGroup {
            Color.blue.frame(height: 36)
            Color.red.frame(height: 36)
        }
        .frame(width: 240)
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: card).cgImage))
        for x in [1, image.pixelsWide - 2] {
            for y in [image.pixelsHigh / 2 - 1, image.pixelsHigh / 2] {
                XCTAssertEqual(try XCTUnwrap(image.colorAt(x: x, y: y)).alphaComponent, 1, accuracy: 0.005)
            }
        }
    }
}
