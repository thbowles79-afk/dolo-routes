import Foundation

/// WGS84 coordinate in degrees. Deliberately not CoreLocation so SkiCore stays portable.
public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Axis-aligned lon/lat box.
public struct BoundingBox: Hashable, Codable, Sendable {
    public var southWest: Coordinate
    public var northEast: Coordinate

    public init(southWest: Coordinate, northEast: Coordinate) {
        self.southWest = southWest
        self.northEast = northEast
    }

    /// From a `[west, south, east, north]` array as written by the data pipeline.
    public init?(wsen: [Double]) {
        guard wsen.count == 4 else { return nil }
        self.init(
            southWest: Coordinate(latitude: wsen[1], longitude: wsen[0]),
            northEast: Coordinate(latitude: wsen[3], longitude: wsen[2])
        )
    }

    public init?(covering coordinates: [Coordinate]) {
        guard let first = coordinates.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for c in coordinates.dropFirst() {
            minLat = min(minLat, c.latitude)
            maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude)
            maxLon = max(maxLon, c.longitude)
        }
        self.init(
            southWest: Coordinate(latitude: minLat, longitude: minLon),
            northEast: Coordinate(latitude: maxLat, longitude: maxLon)
        )
    }

    public var center: Coordinate {
        Coordinate(
            latitude: (southWest.latitude + northEast.latitude) / 2,
            longitude: (southWest.longitude + northEast.longitude) / 2
        )
    }

    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= southWest.latitude && c.latitude <= northEast.latitude
            && c.longitude >= southWest.longitude && c.longitude <= northEast.longitude
    }
}

public enum Geo {
    public static let earthRadiusM = 6_371_008.8

    /// Great-circle distance in meters.
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusM * asin(min(1, h.squareRoot()))
    }

    public static func length(of line: [Coordinate]) -> Double {
        guard line.count > 1 else { return 0 }
        var total = 0.0
        for i in 0..<(line.count - 1) {
            total += distance(line[i], line[i + 1])
        }
        return total
    }

    /// Where a point lies relative to a polyline.
    public struct Projection: Equatable, Sendable {
        /// Meters from the point to the closest point on the line.
        public let distance: Double
        /// Meters along the line (from its start) to that closest point.
        public let along: Double
        /// `along / length`, 0...1.
        public let fraction: Double
        public let coordinate: Coordinate
        public let segmentIndex: Int
    }

    /// Projects `point` onto `line` using a local equirectangular approximation, which is
    /// accurate to well under a meter at ski-area scales.
    public static func project(_ point: Coordinate, onto line: [Coordinate]) -> Projection? {
        guard let first = line.first else { return nil }
        guard line.count > 1 else {
            return Projection(distance: distance(point, first), along: 0, fraction: 0, coordinate: first, segmentIndex: 0)
        }
        let metersPerDegLat = earthRadiusM * .pi / 180
        let metersPerDegLon = metersPerDegLat * cos(point.latitude * .pi / 180)

        var bestD2 = Double.infinity
        var bestAlong = 0.0
        var bestT = 0.0
        var bestIndex = 0
        var cumulative = 0.0

        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let ax = (a.longitude - point.longitude) * metersPerDegLon
            let ay = (a.latitude - point.latitude) * metersPerDegLat
            let bx = (b.longitude - point.longitude) * metersPerDegLon
            let by = (b.latitude - point.latitude) * metersPerDegLat
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? min(1, max(0, -(ax * dx + ay * dy) / len2)) : 0
            let cx = ax + t * dx, cy = ay + t * dy
            let d2 = cx * cx + cy * cy
            let segmentLength = distance(a, b)
            if d2 < bestD2 {
                bestD2 = d2
                bestAlong = cumulative + t * segmentLength
                bestT = t
                bestIndex = i
            }
            cumulative += segmentLength
        }

        let s = line[bestIndex], e = line[bestIndex + 1]
        let coordinate = Coordinate(
            latitude: s.latitude + (e.latitude - s.latitude) * bestT,
            longitude: s.longitude + (e.longitude - s.longitude) * bestT
        )
        return Projection(
            distance: bestD2.squareRoot(),
            along: bestAlong,
            fraction: cumulative > 0 ? bestAlong / cumulative : 0,
            coordinate: coordinate,
            segmentIndex: bestIndex
        )
    }

    /// Point `meters` along a polyline (clamped to its ends).
    public static func coordinate(along line: [Coordinate], meters: Double) -> Coordinate? {
        guard let first = line.first else { return nil }
        if meters <= 0 || line.count == 1 { return first }
        var remaining = meters
        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let seg = distance(a, b)
            if remaining <= seg, seg > 0 {
                let t = remaining / seg
                return Coordinate(
                    latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: a.longitude + (b.longitude - a.longitude) * t
                )
            }
            remaining -= seg
        }
        return line.last
    }

    /// Moves a coordinate by meters east/north (small offsets only). Handy for tests and previews.
    public static func offset(_ c: Coordinate, east: Double, north: Double) -> Coordinate {
        let metersPerDegLat = earthRadiusM * .pi / 180
        let metersPerDegLon = metersPerDegLat * cos(c.latitude * .pi / 180)
        return Coordinate(latitude: c.latitude + north / metersPerDegLat, longitude: c.longitude + east / metersPerDegLon)
    }
}
