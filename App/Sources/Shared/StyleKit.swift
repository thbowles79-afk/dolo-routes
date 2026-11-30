import CoreLocation
import SwiftUI
import UIKit
import SkiCore

/// Piste colors as signposted in the Dolomites (blue / red / black).
enum PisteColors {
    static let blue = UIColor(red: 0.10, green: 0.42, blue: 0.86, alpha: 1)
    static let red = UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1)
    static let black = UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)
    static let green = UIColor(red: 0.13, green: 0.62, blue: 0.30, alpha: 1)
    static let orange = UIColor(red: 0.95, green: 0.55, blue: 0.10, alpha: 1)
    static let unknown = UIColor(white: 0.55, alpha: 1)
    static let lift = UIColor(white: 0.18, alpha: 1)
    static let bus = UIColor(red: 0.06, green: 0.48, blue: 0.45, alpha: 1)
    static let route = UIColor(red: 0.55, green: 0.20, blue: 0.95, alpha: 1)
    static let current = UIColor(red: 1.0, green: 0.78, blue: 0.0, alpha: 1)
    /// Brown, like Italian signs for huts, passes and villages.
    static let place = UIColor(red: 0.48, green: 0.29, blue: 0.14, alpha: 1)

    /// (attribute value, color) pairs for the map layers; "unknown" = no difficulty tag.
    static let byDifficulty: [(String, UIColor)] = [
        (Difficulty.novice.rawValue, green),
        (Difficulty.easy.rawValue, blue),
        (Difficulty.intermediate.rawValue, red),
        (Difficulty.advanced.rawValue, black),
        (Difficulty.expert.rawValue, black),
        (Difficulty.freeride.rawValue, orange),
        ("unknown", unknown),
    ]
}

extension Difficulty {
    var uiColor: UIColor {
        switch self {
        case .novice: PisteColors.green
        case .easy: PisteColors.blue
        case .intermediate: PisteColors.red
        case .advanced, .expert: PisteColors.black
        case .freeride: PisteColors.orange
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}

extension RouteStep.Kind {
    var symbol: String {
        switch self {
        case .lift: "cablecar.fill"
        case .run: "figure.skiing.downhill"
        case .transfer: "figure.walk"
        case .bus: "bus.fill"
        }
    }
}

extension EdgeKind {
    var symbol: String {
        switch self {
        case .lift: "cablecar.fill"
        case .run: "figure.skiing.downhill"
        case .link: "figure.walk"
        case .bus: "bus.fill"
        }
    }
}

extension Place.Kind {
    var symbol: String {
        switch self {
        case .village: "building.2.fill"
        case .pass: "mountain.2.fill"
        case .hut: "house.lodge.fill"
        }
    }
}

/// Brown badge for a village, pass or hut, the same shape as `StepIcon`.
struct PlaceIcon: View {
    let kind: Place.Kind
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(uiColor: PisteColors.place), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Small colored badge for a step or feature.
struct StepIcon: View {
    let kind: RouteStep.Kind
    let difficulty: Difficulty?
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(fill, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch kind {
        case .lift: Color(uiColor: PisteColors.lift)
        case .run: difficulty?.color ?? Color(uiColor: PisteColors.unknown)
        case .transfer: .gray
        case .bus: Color(uiColor: PisteColors.bus)
        }
    }
}

extension Coordinate {
    var clCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(_ c: CLLocationCoordinate2D) {
        self.init(latitude: c.latitude, longitude: c.longitude)
    }
}
