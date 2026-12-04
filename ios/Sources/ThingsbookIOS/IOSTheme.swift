import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ThingsbookCore

public enum IOSPalette {
    public static let accentBlue = Color(red: 0.102, green: 0.451, blue: 0.910)      // #1A73E8
    public static let todayStar = Color(red: 0.961, green: 0.620, blue: 0.043)       // #F59E0B
    public static let eveningIndigo = Color(red: 0.388, green: 0.400, blue: 0.945)   // #6366F1
    public static let inboxBlue = Color(red: 0.055, green: 0.647, blue: 0.914)       // #0EA5E9
    public static let upcomingRose = Color(red: 0.925, green: 0.282, blue: 0.600)    // #EC4899
    public static let anytimeTeal = Color(red: 0.078, green: 0.722, blue: 0.651)     // #14B8A6
    public static let somedayAmber = Color(red: 0.851, green: 0.467, blue: 0.024)    // #D97706
    public static let logbookGreen = Color(red: 0.133, green: 0.773, blue: 0.369)    // #22C55E
    public static let deadlineRed = Color(red: 0.863, green: 0.149, blue: 0.149)     // #DC2626
    public static let milestoneViolet = Color(red: 0.490, green: 0.231, blue: 0.929) // #7D3BED
    public static let areaEmerald = Color(red: 0.063, green: 0.725, blue: 0.506)     // #10B981

    public static func color(for smartView: SmartView) -> Color {
        switch smartView {
        case .inbox: return inboxBlue
        case .today: return todayStar
        case .upcoming: return upcomingRose
        case .anytime: return anytimeTeal
        case .someday: return somedayAmber
        case .logbook: return logbookGreen
        case .trash: return .secondary
        }
    }

    public static func colorFromHex(_ argb: UInt32) -> Color {
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

@MainActor
public enum IOSHaptics {
    public static func lightTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public static func mediumTap() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    public static func taskCompleted() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    public static func selectionChanged() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

public struct IOSProjectProgressRing: View {
    public let progress: Double
    public let inProgressFraction: Double
    public var size: CGFloat = 18
    public var tint: Color = IOSPalette.accentBlue

    public init(
        progress: Double,
        inProgressFraction: Double = 0,
        size: CGFloat = 18,
        tint: Color = IOSPalette.accentBlue
    ) {
        self.progress = min(1.0, max(0.0, progress))
        self.inProgressFraction = min(max(0.0, 1.0 - self.progress), max(0.0, inProgressFraction))
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(tint.opacity(0.28), lineWidth: 1.6)

            if progress > 0 {
                IOSPieSliceShape(startAngle: .degrees(-90), endAngle: .degrees(-90 + 360.0 * progress))
                    .fill(tint)
                    .padding(2.4)
            }

            if inProgressFraction > 0 {
                IOSPieSliceShape(
                    startAngle: .degrees(-90 + 360.0 * progress),
                    endAngle: .degrees(-90 + 360.0 * (progress + inProgressFraction))
                )
                .fill(IOSPalette.todayStar.opacity(0.85))
                .padding(2.4)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct IOSPieSliceShape: Shape {
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.5
        p.move(to: center)
        p.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        p.closeSubpath()
        return p
    }
}

public struct IOSExportBinaryDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.data, .commaSeparatedText, .pdf, .png] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
