import CoreGraphics
import Foundation
import ImageIO

/// Pictures the demo server "takes": camera views and album covers, drawn on demand.
enum DemoImages {
    static func camera(_ entityID: String, at date: Date, calendar: Calendar = .current) -> Data? {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        let isDay = hour > 6 && hour < 20
        let time = date.timeIntervalSince1970
        return draw(width: 960, height: 540) { context in
            let sky = isDay ? [color(0.42, 0.68, 0.93), color(0.82, 0.91, 0.98)] : [color(0.03, 0.05, 0.14), color(0.12, 0.16, 0.3)]
            gradient(context, sky, from: CGPoint(x: 0, y: 540), to: CGPoint(x: 0, y: 200))
            // Sun or moon, moving through the day.
            let progress = isDay ? (hour - 6) / 14 : (hour < 12 ? hour + 4 : hour - 20) / 10
            context.setFillColor(isDay ? color(1, 0.93, 0.6) : color(0.92, 0.93, 0.98))
            context.fillEllipse(in: CGRect(x: 80 + 740 * progress, y: 370 + 90 * sin(.pi * progress), width: 56, height: 56))
            // Drifting clouds show that the picture is live.
            context.setFillColor(color(1, 1, 1, isDay ? 0.75 : 0.12))
            for index in 0..<3 {
                let x = (time * Double(9 + index * 4) + Double(index) * 380).truncatingRemainder(dividingBy: 1200) - 180
                let y = 400 + Double(index) * 36
                for blob in 0..<3 { context.fillEllipse(in: CGRect(x: x + Double(blob) * 46, y: y + (blob == 1 ? 14 : 0), width: 92, height: 42)) }
            }
            let shade = isDay ? 1.0 : 0.35
            context.setFillColor(color(0.36 * shade, 0.62 * shade, 0.34 * shade))
            context.fillEllipse(in: CGRect(x: -200, y: -180, width: 900, height: 430))
            context.setFillColor(color(0.3 * shade, 0.55 * shade, 0.29 * shade))
            context.fill(CGRect(x: 0, y: 0, width: 960, height: 175))
            if entityID.contains("driveway") {
                context.setFillColor(color(0.5 * shade, 0.5 * shade, 0.53 * shade))
                context.addLines(between: [CGPoint(x: 260, y: 0), CGPoint(x: 700, y: 0), CGPoint(x: 560, y: 190), CGPoint(x: 400, y: 190)])
                context.fillPath()
                house(context, x: 330, y: 180, shade: shade, isDay: isDay, garage: true)
            } else {
                house(context, x: 640, y: 150, shade: shade, isDay: isDay, garage: false)
                for index in 0..<4 {
                    let x = 70 + Double(index) * 130, sway = 3 * sin(time / 2 + Double(index))
                    context.setFillColor(color(0.4 * shade, 0.27 * shade, 0.16 * shade))
                    context.fill(CGRect(x: x + 28, y: 110, width: 12, height: 60))
                    context.setFillColor(color(0.18 * shade, 0.45 * shade, 0.22 * shade))
                    context.fillEllipse(in: CGRect(x: x + sway, y: 150, width: 70, height: 96))
                }
            }
        }
    }

    static func cover(_ title: String) -> Data? {
        let hue = Double(DemoNoise.hash(title) % 360)
        let (a, b) = (DemoColor.rgb(hue: hue, saturation: 70), DemoColor.rgb(hue: hue + 70, saturation: 85))
        return draw(width: 480, height: 480) { context in
            gradient(context, [color(a[0] / 255, a[1] / 255, a[2] / 255), color(b[0] / 330, b[1] / 330, b[2] / 330)],
                     from: .zero, to: CGPoint(x: 480, y: 480))
            context.setStrokeColor(color(1, 1, 1, 0.45))
            context.setLineWidth(7)
            for ring in 1...5 {
                let radius = Double(ring) * 38
                context.strokeEllipse(in: CGRect(x: 240 - radius, y: 240 - radius, width: radius * 2, height: radius * 2))
            }
        }
    }

    // MARK: Drawing

    private static func house(_ context: CGContext, x: Double, y: Double, shade: Double, isDay: Bool, garage: Bool) {
        context.setFillColor(color(0.93 * shade, 0.89 * shade, 0.82 * shade))
        context.fill(CGRect(x: x, y: y, width: 260, height: 130))
        context.setFillColor(color(0.6 * shade, 0.27 * shade, 0.22 * shade))
        context.addLines(between: [CGPoint(x: x - 24, y: y + 130), CGPoint(x: x + 284, y: y + 130), CGPoint(x: x + 130, y: y + 215)])
        context.fillPath()
        context.setFillColor(isDay ? color(0.55, 0.75, 0.88) : color(1, 0.84, 0.45))
        if garage {
            context.fill(CGRect(x: x + 190, y: y + 60, width: 44, height: 40))
            context.setFillColor(color(0.7 * shade, 0.72 * shade, 0.75 * shade))
            context.fill(CGRect(x: x + 40, y: y, width: 125, height: 92))
        } else {
            context.fill(CGRect(x: x + 28, y: y + 56, width: 48, height: 42))
            context.fill(CGRect(x: x + 184, y: y + 56, width: 48, height: 42))
            context.setFillColor(color(0.35 * shade, 0.24 * shade, 0.18 * shade))
            context.fill(CGRect(x: x + 108, y: y, width: 44, height: 84))
        }
    }

    private static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    private static func gradient(_ context: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        body(context)
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Colour conversions a real light integration does for `rgb_color`.
enum DemoColor {
    static func rgb(hue: Double, saturation: Double) -> [Double] {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = max(0, min(100, saturation)) / 100
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return [r, g, b].map { (($0 + 1 - c) * 255).rounded() }
    }

    static func hs(red: Double, green: Double, blue: Double) -> [Double] {
        let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
        guard delta > 0 else { return [0, 0] }
        var hue = high == red ? (green - blue) / delta : high == green ? (blue - red) / delta + 2 : (red - green) / delta + 4
        hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        return [(hue * 10).rounded() / 10, (delta / high * 1000).rounded() / 10]
    }

    /// Tanner Helland's approximation, as Home Assistant uses it.
    static func rgb(kelvin: Double) -> [Double] {
        let t = max(1000, min(12000, kelvin)) / 100
        let red = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let green = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let blue = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        return [red, green, blue].map { max(0, min(255, $0)).rounded() }
    }
}
