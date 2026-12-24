import CoreLocation
import Darwin
import Foundation

private struct Query {
    let latitude: Double
    let longitude: Double
    let radius: CLLocationDistance

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

private struct Generator {
    private var state: UInt64 = 0xA5A5_1234_89AB_CDEF

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
}

private func makeStops(
    count: Int,
    latitude: ClosedRange<Double>,
    longitude: ClosedRange<Double>,
    seed: UInt64
) -> [TransitStop] {
    var generator = Generator()
    for _ in 0..<seed { _ = generator.next() }
    return (0..<count).map { index in
        TransitStop(
            id: "stop-\(index)",
            name: "Stop \(index)",
            coordinate: Coordinate(
                latitude: generator.double(in: latitude),
                longitude: generator.double(in: longitude)
            ),
            provider: "Benchmark"
        )
    }
}

private func baseline(_ query: Query, stops: [TransitStop]) -> [TransitStop] {
    guard query.radius > 0 else { return [] }
    let origin = CLLocation(latitude: query.latitude, longitude: query.longitude)
    let nearby = stops.compactMap { stop -> (stop: TransitStop, distance: CLLocationDistance)? in
        let location = CLLocation(latitude: stop.coordinate.latitude, longitude: stop.coordinate.longitude)
        let distance = origin.distance(from: location)
        return distance <= query.radius ? (stop, distance) : nil
    }
    return nearby.sorted { $0.distance < $1.distance }.map(\.stop)
}

private func residentBytes() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { fatalError("task_info failed: \(result)") }
    return info.resident_size
}

private func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
}

private func median(_ values: [Double]) -> Double {
    values.sorted()[values.count / 2]
}

@main
private struct NearbyStopsBenchmark {
    static func main() {
        let propertyStops = makeStops(count: 1_500, latitude: -89.9...89.9, longitude: -179.9...179.9, seed: 7)
        let propertyIndex = TransitNearbyStopIndex(stops: propertyStops)
        var random = Generator()
        let radii: [Double] = [0, 1, 100, 1_500, 50_000, 500_000, 10_000_000, .infinity, .nan]
        var failures = 0
        var cases = 0
        for index in 0..<180 {
            let query = Query(
                latitude: index % 9 == 0 ? 89.99 : random.double(in: -90...90),
                longitude: index % 11 == 0 ? 179.99 : random.double(in: -180...180),
                radius: radii[index % radii.count]
            )
            failures += Set(baseline(query, stops: propertyStops).map(\.id)) ==
                Set(propertyIndex.search(around: query.coordinate, radius: query.radius, stops: propertyStops).map(\.id)) ? 0 : 1
            cases += 1
        }

        let edgeStops = propertyStops + [
            TransitStop(id: "invalid", name: "Invalid", coordinate: Coordinate(latitude: .nan, longitude: 0), provider: "Benchmark")
        ]
        let edgeIndex = TransitNearbyStopIndex(stops: edgeStops)
        for query in [
            Query(latitude: 0, longitude: 0, radius: .infinity),
            Query(latitude: 0, longitude: 0, radius: .nan),
            Query(latitude: .nan, longitude: 0, radius: 1_500),
            Query(latitude: 91, longitude: 0, radius: 1_500),
            Query(latitude: 0, longitude: 0, radius: -1)
        ] {
            failures += Set(baseline(query, stops: edgeStops).map(\.id)) ==
                Set(edgeIndex.search(around: query.coordinate, radius: query.radius, stops: edgeStops).map(\.id)) ? 0 : 1
            cases += 1
        }

        let stops = makeStops(count: 50_000, latitude: 22.1...22.6, longitude: 113.8...114.5, seed: 11)
        let memoryBefore = residentBytes()
        let buildStart = ContinuousClock.now
        let index = TransitNearbyStopIndex(stops: stops)
        let buildMilliseconds = milliseconds(buildStart.duration(to: .now))
        let memoryAfter = residentBytes()
        let queries = (0..<31).map { offset in
            Query(
                latitude: 22.28 + Double(offset % 7) * 0.001,
                longitude: 114.16 + Double(offset % 5) * 0.001,
                radius: 1_500
            )
        }
        for query in queries {
            failures += Set(baseline(query, stops: stops).map(\.id)) ==
                Set(index.search(around: query.coordinate, radius: query.radius, stops: stops).map(\.id)) ? 0 : 1
            cases += 1
        }
        let baselineTimes = queries.map { query -> Double in
            let start = ContinuousClock.now
            _ = baseline(query, stops: stops)
            return milliseconds(start.duration(to: .now))
        }
        let candidateTimes = queries.map { query -> Double in
            let start = ContinuousClock.now
            _ = index.search(around: query.coordinate, radius: query.radius, stops: stops)
            return milliseconds(start.duration(to: .now))
        }
        let baselineMedian = median(baselineTimes)
        let candidateMedian = median(candidateTimes)
        print(String(
            format: "architecture=grid-cell seed=7/11 stops=50000 property_cases=%d edge_failures=%d/%d build_ms=%.3f baseline_median_ms=%.3f candidate_median_ms=%.3f speedup=%.2fx resident_delta_bytes=%llu",
            cases - queries.count,
            failures,
            cases,
            buildMilliseconds,
            baselineMedian,
            candidateMedian,
            candidateMedian == 0 ? 0 : baselineMedian / candidateMedian,
            memoryAfter > memoryBefore ? memoryAfter - memoryBefore : 0
        ))
        if failures > 0 { exit(1) }
    }
}
