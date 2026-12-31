// swift tools/icon/make_icon.swift            writes the app icon into the asset catalog
// swift tools/icon/make_icon.swift <folder>   also writes every idea at 1024, 180 and 60 px there
import CoreGraphics
import Foundation
import ImageIO

let side = 1024.0
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

enum Variant: String, CaseIterable { case standard, dark, tinted }

struct Ink {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }

    func mixed(_ other: Ink, _ t: Double) -> Ink {
        Ink(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }

    /// The system colours the tinted icon itself, and wants grey.
    func colour(_ variant: Variant, alpha: Double = 1) -> CGColor {
        let grey = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let ink = variant == .tinted ? Ink(grey, grey, grey) : self
        return CGColor(colorSpace: sRGB, components: [ink.r, ink.g, ink.b, alpha])!
    }
}

typealias Idea = (CGContext, Variant) -> Void

let night = Ink(0.05, 0.05, 0.16), dusk = Ink(0.22, 0.12, 0.42), black = Ink(0, 0, 0)
let lamp = Ink(1.0, 0.85, 0.52)

func fill(_ context: CGContext, _ variant: Variant, from low: Ink, to high: Ink) {
    let dimmed = variant == .standard ? 0.0 : variant == .dark ? 0.72 : 0.92
    let stops = [low.mixed(black, dimmed), high.mixed(black, dimmed)].map { $0.colour(variant) }
    let gradient = CGGradient(colorsSpace: sRGB, colors: stops as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])
}

/// Light from the near walls has arrived. The far wall is still dark behind the wavefront.
let wavefront: Idea = { context, variant in
    fill(context, variant, from: black, to: black)
    let far = CGRect(x: 362, y: 392, width: 300, height: 300)
    let corners = [CGPoint(x: 0, y: 0), CGPoint(x: side, y: 0), CGPoint(x: side, y: side), CGPoint(x: 0, y: side)]
    let inner = [
        CGPoint(x: far.minX, y: far.minY), CGPoint(x: far.maxX, y: far.minY),
        CGPoint(x: far.maxX, y: far.maxY), CGPoint(x: far.minX, y: far.maxY),
    ]
    let walls = [Ink(1.0, 0.62, 0.28), Ink(0.86, 0.34, 0.26), Ink(1.0, 0.80, 0.55), Ink(0.95, 0.46, 0.24)]
    for (i, wall) in walls.enumerated() {
        let next = (i + 1) % 4
        context.addLines(between: [corners[i], corners[next], inner[next], inner[i]])
        context.closePath()
        context.setFillColor(wall.colour(variant))
        context.fillPath()
    }
    let centre = CGPoint(x: 512, y: 542), radius = 330.0
    let edge = CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)
    context.setFillColor(night.mixed(black, 0.5).colour(variant))
    context.fillEllipse(in: edge)
    context.setShadow(offset: .zero, blur: 90, color: lamp.colour(variant))
    context.setStrokeColor(Ink(1, 0.97, 0.88).colour(variant))
    context.setLineWidth(44)
    context.strokeEllipse(in: edge)
}

/// A raised hand above its wrist, about 1 unit tall, in overlapping parts.
let hand: [CGPath] = {
    func finger(_ from: CGPoint, _ to: CGPoint, _ width: Double) -> CGPath {
        let line = CGMutablePath()
        line.addLines(between: [from, to])
        return line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
    return [
        finger(CGPoint(x: -0.17, y: 0.36), CGPoint(x: -0.29, y: 0.70), 0.15),
        finger(CGPoint(x: -0.06, y: 0.40), CGPoint(x: -0.10, y: 0.87), 0.16),
        finger(CGPoint(x: 0.08, y: 0.40), CGPoint(x: 0.10, y: 0.86), 0.16),
        finger(CGPoint(x: 0.17, y: 0.36), CGPoint(x: 0.29, y: 0.72), 0.15),
        finger(CGPoint(x: -0.10, y: 0.14), CGPoint(x: -0.42, y: 0.36), 0.16),
        CGPath(
            roundedRect: CGRect(x: -0.25, y: 0.0, width: 0.50, height: 0.52), cornerWidth: 0.18, cornerHeight: 0.18,
            transform: nil),
    ]
}()

/// The same wave, seen later and smaller the farther its light had to come.
let echoes: Idea = { context, variant in
    fill(context, variant, from: dusk, to: night)
    let steps: [(x: Double, y: Double, size: Double, lean: Double, ink: Ink)] = [
        (796, 640, 330, -0.46, Ink(0.50, 0.28, 0.80)),
        (672, 420, 500, -0.20, Ink(0.96, 0.36, 0.42)),
        (452, 150, 740, 0.10, Ink(1.0, 0.86, 0.55)),
    ]
    for step in steps {
        var place = CGAffineTransform(translationX: step.x, y: step.y).rotated(by: step.lean).scaledBy(x: step.size, y: step.size)
        context.setShadow(offset: .zero, blur: 50, color: black.colour(variant, alpha: 0.6))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(step.ink.colour(variant))
        for part in hand {
            context.addPath(part.copy(using: &place)!)
            context.fillPath()
        }
        context.endTransparencyLayer()
    }
}

/// Two clocks in step, one near and one far. The far one is seen late.
let clocks: Idea = { context, variant in
    fill(context, variant, from: dusk, to: night)
    func clock(_ centre: CGPoint, _ radius: Double, _ turn: Double, _ face: Ink, _ hand: Ink) {
        context.setShadow(offset: .zero, blur: 60, color: black.colour(variant, alpha: 0.6))
        context.setFillColor(face.colour(variant))
        context.fillEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setLineCap(.round)
        context.setStrokeColor(hand.colour(variant))
        context.setLineWidth(radius * 0.2)
        let angle = 2 * .pi * turn
        context.move(to: centre)
        context.addLine(to: CGPoint(x: centre.x + radius * 0.66 * sin(angle), y: centre.y + radius * 0.66 * cos(angle)))
        context.strokePath()
        context.setFillColor(hand.colour(variant))
        let hub = radius * 0.17
        context.fillEllipse(in: CGRect(x: centre.x - hub, y: centre.y - hub, width: 2 * hub, height: 2 * hub))
    }
    clock(CGPoint(x: 716, y: 742), 176, -0.125, Ink(0.62, 0.36, 0.78), night)
    clock(CGPoint(x: 408, y: 400), 318, 0.125, lamp, Ink(0.80, 0.20, 0.10))
}

func image(_ idea: Idea, _ variant: Variant, pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    if pixels == Int(side) {
        idea(context, variant)
    } else {
        context.interpolationQuality = .high
        context.draw(image(idea, variant, pixels: Int(side)), in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    }
    return context.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("cannot write \(url.path)") }
}

let chosen = echoes
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appending(path: "SlowLight/Assets.xcassets/AppIcon.appiconset")
for variant in Variant.allCases {
    write(image(chosen, variant, pixels: 1024), to: catalog.appending(path: "icon-\(variant.rawValue).png"))
}

if let folder = CommandLine.arguments.dropFirst().first.map({ URL(fileURLWithPath: $0) }) {
    for (name, idea) in [("wavefront", wavefront), ("echoes", echoes), ("clocks", clocks)] {
        for variant in Variant.allCases {
            for pixels in [1024, 180, 60] {
                write(image(idea, variant, pixels: pixels), to: folder.appending(path: "\(name)-\(variant.rawValue)-\(pixels).png"))
            }
        }
    }
}
