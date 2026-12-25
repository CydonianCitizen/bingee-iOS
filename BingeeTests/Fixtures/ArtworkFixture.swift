#if !DEBUG
import Foundation
import UIKit

/// Synthetic travel prints, generated locally with a stable palette per filename.
enum ArtworkFixture {
    static func data(_ url: URL) -> Data {
        let seed = url.lastPathComponent.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 360, height: 540)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
            let context = renderer.cgContext
            let hue = CGFloat(seed % 100) / 100
            func color(_ offset: CGFloat, _ brightness: CGFloat) -> CGColor {
                UIColor(hue: (hue + offset).truncatingRemainder(dividingBy: 1),
                        saturation: 0.64, brightness: brightness, alpha: 1).cgColor
            }
            let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [color(0, 0.55), color(0.13, 1)] as CFArray, locations: nil)!
            context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 380), options: .drawsAfterEndLocation)
            context.setFillColor(UIColor(red: 1, green: 0.91, blue: 0.68, alpha: 1).cgColor)
            context.fillEllipse(in: CGRect(x: 30 + seed % 140, y: 92, width: 160, height: 160))
            for layer in 0...5 {
                context.setFillColor(color(0.95, 0.67 - CGFloat(layer) * 0.1))
                context.move(to: CGPoint(x: 0, y: 540))
                for x in stride(from: 0, through: 360, by: 6) {
                    let phase = Double(seed + layer * 19) + Double(x) / 77
                    let y = Double(242 + layer * 42) + 52 * sin(phase) + 12 * cos(phase * 4)
                    context.addLine(to: CGPoint(x: CGFloat(x), y: y))
                }
                context.addLine(to: CGPoint(x: 360, y: 540))
                context.fillPath()
            }
        }
    }
}
#endif
