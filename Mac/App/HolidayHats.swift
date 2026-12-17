import SwiftUI

private extension CGRect {
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: minX + x * width, y: minY + y * height)
    }
}

struct SantaHatBody: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: rect.at(0.12, 0.84))
            p.addCurve(to: rect.at(0.50, 0.10), control1: rect.at(0.12, 0.48), control2: rect.at(0.28, 0.12))
            p.addCurve(to: rect.at(0.86, 0.50), control1: rect.at(0.70, 0.08), control2: rect.at(0.86, 0.24))
            p.addCurve(to: rect.at(0.69, 0.35), control1: rect.at(0.80, 0.42), control2: rect.at(0.74, 0.36))
            p.addCurve(to: rect.at(0.90, 0.84), control1: rect.at(0.74, 0.52), control2: rect.at(0.86, 0.66))
            p.closeSubpath()
        }
    }
}

struct SantaHatHighlight: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: rect.at(0.22, 0.76))
            p.addCurve(to: rect.at(0.46, 0.18), control1: rect.at(0.22, 0.50), control2: rect.at(0.32, 0.24))
        }
    }
}

struct SantaHat: View {
    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            let w = proxy.size.width
            ZStack {
                SantaHatBody()
                    .fill(LinearGradient(colors: [Color(red: 0.96, green: 0.22, blue: 0.24),
                                                  Color(red: 0.70, green: 0.06, blue: 0.11)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                SantaHatBody()
                    .stroke(Color(red: 0.42, green: 0.02, blue: 0.06).opacity(0.55), lineWidth: max(0.6, w / 70))
                SantaHatHighlight()
                    .stroke(.white.opacity(0.32), style: StrokeStyle(lineWidth: w / 22, lineCap: .round))
                Brim(rect: rect, frame: Self.brim(in: rect))
                Pom(color: .white, shade: Color(white: 0.80), diameter: w * Self.pomSize)
                    .position(rect.at(Self.pom.x, Self.pom.y))
            }
        }
        .shadow(color: .black.opacity(0.35), radius: HatShadow.radius, y: HatShadow.offset)
    }

    private static let pom = CGPoint(x: 0.86, y: 0.50)
    private static let pomSize: CGFloat = 0.22

    private static func brim(in rect: CGRect) -> CGRect { Brim.frame(in: rect, top: 0.74, inset: 0.02) }

    static func outline(in rect: CGRect) -> Path {
        var path = SantaHatBody().path(in: rect)
        path.addRect(brim(in: rect))
        path.addEllipse(in: pomFrame(at: rect.at(pom.x, pom.y), diameter: rect.width * pomSize))
        return path
    }
}

struct PartyHatCone: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: rect.at(0.50, 0.08))
            p.addLine(to: rect.at(0.82, 0.86))
            p.addQuadCurve(to: rect.at(0.18, 0.86), control: rect.at(0.50, 0.94))
            p.closeSubpath()
        }
    }
}

/// Gold bands across the cone, drawn wide and clipped by it.
struct PartyHatStripes: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            let band = rect.height * 0.085
            for i in 0..<6 {
                let y = rect.minY + rect.height * (0.20 + CGFloat(i) * 0.15)
                p.move(to: CGPoint(x: rect.minX, y: y + rect.width * 0.18))
                p.addLine(to: CGPoint(x: rect.maxX, y: y - rect.width * 0.18))
                p.addLine(to: CGPoint(x: rect.maxX, y: y - rect.width * 0.18 + band))
                p.addLine(to: CGPoint(x: rect.minX, y: y + rect.width * 0.18 + band))
                p.closeSubpath()
            }
        }
    }
}

struct PartyHat: View {
    private static let gold = Color(red: 1.0, green: 0.80, blue: 0.24)

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            let w = proxy.size.width
            ZStack {
                PartyHatCone()
                    .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.38, blue: 0.98),
                                                  Color(red: 0.36, green: 0.14, blue: 0.72)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                PartyHatStripes()
                    .fill(LinearGradient(colors: [Self.gold, Color(red: 0.93, green: 0.62, blue: 0.10)],
                                         startPoint: .leading, endPoint: .trailing))
                    .clipShape(PartyHatCone())
                PartyHatCone()
                    .stroke(Color(red: 0.22, green: 0.06, blue: 0.46).opacity(0.6), lineWidth: max(0.6, w / 70))
                Path { p in
                    p.move(to: rect.at(0.44, 0.24))
                    p.addLine(to: rect.at(0.30, 0.78))
                }
                .stroke(.white.opacity(0.28), style: StrokeStyle(lineWidth: w / 24, lineCap: .round))
                Capsule()
                    .fill(LinearGradient(colors: [Self.gold, Color(red: 0.85, green: 0.55, blue: 0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().stroke(Color(red: 0.55, green: 0.32, blue: 0.02).opacity(0.6), lineWidth: max(0.5, w / 90)))
                    .frame(width: Self.band(in: rect).width, height: Self.band(in: rect).height)
                    .position(rect.at(Self.bandCenter.x, Self.bandCenter.y))
                Pom(color: Color(red: 1.0, green: 0.42, blue: 0.70), shade: Color(red: 0.86, green: 0.20, blue: 0.52),
                    diameter: w * Self.pomSize)
                    .position(rect.at(Self.pom.x, Self.pom.y))
            }
        }
        .shadow(color: .black.opacity(0.35), radius: HatShadow.radius, y: HatShadow.offset)
    }

    private static let pom = CGPoint(x: 0.50, y: 0.08)
    private static let pomSize: CGFloat = 0.22
    private static let bandCenter = CGPoint(x: 0.50, y: 0.88)

    private static func band(in rect: CGRect) -> CGRect {
        let size = CGSize(width: rect.width * 0.74, height: rect.height * 0.13)
        let center = rect.at(bandCenter.x, bandCenter.y)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    static func outline(in rect: CGRect) -> Path {
        var path = PartyHatCone().path(in: rect)
        path.addRect(band(in: rect))
        path.addEllipse(in: pomFrame(at: rect.at(pom.x, pom.y), diameter: rect.width * pomSize))
        return path
    }
}

enum HatShadow {
    static let radius: CGFloat = 1.2
    static let offset: CGFloat = 0.8
}

private func pomFrame(at center: CGPoint, diameter: CGFloat) -> CGRect {
    CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
}

private struct Brim: View {
    let rect: CGRect
    let frame: CGRect

    static func frame(in rect: CGRect, top: CGFloat, inset: CGFloat) -> CGRect {
        let height = rect.height * (0.98 - top)
        let width = rect.width * (1 - 2 * inset)
        return CGRect(x: rect.midX - width / 2, y: rect.height * top, width: width, height: height)
    }

    var body: some View {
        let shape = Capsule()
        shape
            .fill(LinearGradient(colors: [.white, Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.stroke(Color(white: 0.55).opacity(0.6), lineWidth: max(0.5, rect.width / 90)))
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
    }
}

private struct Pom: View {
    let color: Color
    let shade: Color
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, shade], center: UnitPoint(x: 0.35, y: 0.32),
                                 startRadius: 0, endRadius: diameter * 0.65))
            .frame(width: diameter, height: diameter)
    }
}

struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let pinch: CGFloat = 0.12
        return Path { p in
            p.move(to: CGPoint(x: c.x, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: c.y),
                           control: CGPoint(x: c.x + rect.width * pinch, y: c.y - rect.height * pinch))
            p.addQuadCurve(to: CGPoint(x: c.x, y: rect.maxY),
                           control: CGPoint(x: c.x + rect.width * pinch, y: c.y + rect.height * pinch))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: c.y),
                           control: CGPoint(x: c.x - rect.width * pinch, y: c.y + rect.height * pinch))
            p.addQuadCurve(to: CGPoint(x: c.x, y: rect.minY),
                           control: CGPoint(x: c.x - rect.width * pinch, y: c.y - rect.height * pinch))
            p.closeSubpath()
        }
    }
}
