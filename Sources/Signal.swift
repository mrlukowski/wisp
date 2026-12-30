import AppKit

enum Signal {
    // A single short UI sound. Rounded attack and decay avoid a click at either end.
    static func tone() -> Data {
        let rate = 44_100
        let frames = rate * 38 / 100
        var data = Data()
        func ascii(_ text: String) { data.append(contentsOf: text.utf8) }
        func word<T: FixedWidthInteger>(_ x: T) {
            var n = x.littleEndian
            withUnsafeBytes(of: &n) { data.append(contentsOf: $0) }
        }
        ascii("RIFF")
        word(UInt32(36 + frames * 2))
        ascii("WAVEfmt ")
        word(UInt32(16))
        word(UInt16(1))
        word(UInt16(1))
        word(UInt32(rate))
        word(UInt32(rate * 2))
        word(UInt16(2))
        word(UInt16(16))
        ascii("data")
        word(UInt32(frames * 2))
        for index in 0..<frames {
            let time = Double(index) / Double(rate)
            let phase = Double.pi * 2 * (695 * time - 4.5 * (1 - exp(-time * 48)))
            let fade = min(1.0, Double(frames - index - 1) / 1600)
            let shape = (1 - exp(-time * 230)) * exp(-time * 13) * fade
            let wave = sin(phase) + 0.075 * exp(-time * 32) * sin(phase * 2)
            word(Int16(10_500 * shape * wave))
        }
        return data
    }

    static func icon(alert: Bool, unavailable: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            if alert || unavailable {
                (alert ? NSColor(srgbRed: 0.97, green: 0.15, blue: 0.17, alpha: 1)
                       : NSColor.systemOrange).setFill()
                let base = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 0.5, width: 17, height: 17))
                base.fill()
                NSColor.white.withAlphaComponent(0.7).setStroke()
                base.lineWidth = 0.6
                base.stroke()
                NSColor.white.setFill()
                NSBezierPath(roundedRect: NSRect(x: 8.8, y: 3.4, width: 2.4, height: 7.3),
                             xRadius: 1.2, yRadius: 1.2).fill()
                NSBezierPath(ovalIn: NSRect(x: 8.65, y: 12, width: 2.7, height: 2.7)).fill()
            } else {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: 1.4, y: 9.5))
                p.curve(to: NSPoint(x: 7.2, y: 3.8), controlPoint1: NSPoint(x: 4.7, y: 9.5),
                        controlPoint2: NSPoint(x: 5.2, y: 3.8))
                p.curve(to: NSPoint(x: 12.2, y: 14.2), controlPoint1: NSPoint(x: 10.1, y: 3.8),
                        controlPoint2: NSPoint(x: 9.0, y: 14.2))
                p.curve(to: NSPoint(x: 18.6, y: 8.1), controlPoint1: NSPoint(x: 14.2, y: 14.2),
                        controlPoint2: NSPoint(x: 14.6, y: 8.1))
                p.lineWidth = 2.25
                p.lineCapStyle = .round
                NSColor.black.setStroke()
                p.stroke()
            }
            return true
        }
        image.isTemplate = !alert && !unavailable
        return image
    }
}
