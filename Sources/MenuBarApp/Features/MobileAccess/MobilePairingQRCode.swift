import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import StationCore

enum MobilePairingQRCode {
    static func image(for url: URL) -> NSImage? {
        guard let output = code(for: url)?.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        else { return nil }
        // Keeping the Core Image representation avoids depending on a Metal renderer for
        // a bitmap that AppKit can draw directly, including on headless test machines.
        let representation = NSCIImageRep(ciImage: output)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    // The code as a grid of squares, for a drawing that places each one itself. The
    // generator's quiet margin is cut away, so the grid starts at the top left eye.
    static func matrix(for url: URL) -> QRMatrix? {
        guard let output = code(for: url) else { return nil }
        let extent = output.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0 else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var pixels = [UInt8](repeating: 255, count: width * height)
        context.render(output, toBitmap: &pixels, rowBytes: width, bounds: extent,
                       format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        let dark = pixels.map { $0 < 128 }
        let rows = (0..<height).filter { row in (0..<width).contains { dark[row * width + $0] } }
        let columns = (0..<width).filter { column in (0..<height).contains { dark[$0 * width + column] } }
        guard let top = rows.first, let bottom = rows.last,
              let left = columns.first, let right = columns.last else { return nil }
        let side = min(bottom - top, right - left) + 1
        var cells = [Bool](repeating: false, count: side * side)
        for row in 0..<side {
            for column in 0..<side {
                cells[row * side + column] = dark[(top + row) * width + left + column]
            }
        }
        return QRMatrix(side: side, cells: cells)
    }

    private static func code(for url: URL) -> CIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage
    }
}

struct QRMatrix: Equatable {
    let side: Int
    // Row by row from the top left. True is a dark square.
    let cells: [Bool]

    func isDark(row: Int, column: Int) -> Bool { cells[row * side + column] }

    // The three corner eyes, which are drawn as whole shapes rather than squares.
    func isInEye(row: Int, column: Int) -> Bool {
        (row < 7 && column < 7) || (row < 7 && column >= side - 7) || (row >= side - 7 && column < 7)
    }
}
