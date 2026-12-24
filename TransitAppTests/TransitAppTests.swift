//
//  TransitAppTests.swift
//  TransitAppTests
//
//  Created by Henry Lam on 2/5/2025.
//

import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import TransitApp

@MainActor
struct TransitAppTests {

    private struct StubProvider: TransitProvider {
        let providerID: String
        let endpoints: [TransitEndpoint]
        let snapshot: TransitSnapshot

        init(providerID: String = "Stub", snapshot: TransitSnapshot, endpoint: URL = URL(string: "https://example.com")!) {
            self.providerID = providerID
            self.snapshot = snapshot
            self.endpoints = [TransitEndpoint(id: providerID, provider: providerID, mode: .bus, purpose: "stub", url: endpoint, refreshInterval: 30)]
        }

        func fetchSnapshot(using client: TransitHTTPClient) async throws -> TransitSnapshot {
            snapshot
        }
    }

    @Test func snapshotMergeDeduplicatesStopsAndKeepsLatestTimestamp() {
        let stop = TransitStop(
            id: "KMB-1",
            name: "Central",
            coordinate: Coordinate(latitude: 22.28, longitude: 114.16),
            provider: "KMB"
        )
        let secondStop = TransitStop(
            id: "KMB-2",
            name: "Causeway Bay",
            coordinate: Coordinate(latitude: 22.28, longitude: 114.19),
            provider: "KMB"
        )
        let earlier = TransitSnapshot(stops: [stop], fetchedAt: Date(timeIntervalSince1970: 1))
        let later = TransitSnapshot(stops: [stop, secondStop], fetchedAt: Date(timeIntervalSince1970: 2))

        let merged = earlier.merged(with: later)

        #expect(merged.stops.count == 2)
        #expect(merged.fetchedAt == later.fetchedAt)
    }

    @Test func normalizerRemovesDuplicateAndInvalidStops() {
        let valid = TransitStop(id: "stop", name: "Central", coordinate: Coordinate(latitude: 22.28, longitude: 114.16), provider: "Stub")
        let invalid = TransitStop(id: "invalid", name: "Invalid", coordinate: Coordinate(latitude: 200, longitude: 114.16), provider: "Stub")
        let normalized = TransitNormalizer().normalize(TransitSnapshot(stops: [valid, valid, invalid]))

        #expect(normalized.stops == [valid])
    }

    @Test func registryExposesFailedProviderHealthInsteadOfSilentlyDroppingError() async {
        struct FailingProvider: TransitProvider {
            let providerID = "Failing"
            let endpoints = [TransitEndpoint(id: "failing", provider: "Failing", mode: .bus, purpose: "test", url: URL(string: "https://example.com")!, refreshInterval: 30)]

            func fetchSnapshot(using client: TransitHTTPClient) async throws -> TransitSnapshot {
                throw TransitError.unavailable(provider: providerID, underlying: "offline")
            }
        }

        let result = await TransitProviderRegistry(providers: [FailingProvider()]).fetchAll(using: TransitHTTPClient(maxAttempts: 1))
        #expect(result.0.stops.isEmpty)
        #expect(result.1.first?.health == .unavailable)
        #expect(result.1.first?.message?.contains("offline") == true)
    }

    @Test func arrivalMinutesAreNeverNegative() {
        let arrival = Arrival(
            id: "arrival",
            routeID: "route",
            routeNumber: "1A",
            destination: "Central",
            mode: .bus,
            expectedAt: .now.addingTimeInterval(-60),
            status: nil,
            provider: "KMB",
            observedAt: .now
        )

        #expect(arrival.minutesAway == 0)
    }

    @Test func httpClientRejectsInvalidHttpResponses() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.response = (HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))

        let client = TransitHTTPClient(session: URLSession(configuration: config))

        do {
            _ = try await client.get(TransitSnapshot.self, from: URL(string: "https://example.com")!)
            Issue.record("Expected an invalid response error for a 500 status code.")
        } catch TransitError.invalidResponse {
            // expected
        }
    }

    @Test func transitStoreRefreshMergesAndPersistsIncomingData() async throws {
        let arrival = Arrival(
            id: "arrival-1",
            routeID: "route-1",
            routeNumber: "1A",
            destination: "Central",
            mode: .bus,
            expectedAt: .now.addingTimeInterval(600),
            status: nil,
            provider: "KMB",
            observedAt: .now
        )
        let snapshot = TransitSnapshot(stops: [TransitStop(id: "stop-1", name: "Central", coordinate: Coordinate(latitude: 22.28, longitude: 114.16), provider: "KMB")], arrivals: [arrival], fetchedAt: .now)
        let store = TransitStore(registry: TransitProviderRegistry(providers: [StubProvider(providerID: "KMB", snapshot: snapshot)]), client: TransitHTTPClient())
        let container = try ModelContainer(for: CachedTransitSnapshot.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        store.attach(context: context)
        await store.refresh(force: true)

        #expect(store.snapshot.stops.count == 1)
        #expect(store.snapshot.arrivals.count == 1)
        #expect(store.lastError == nil)
        #expect(try context.fetch(FetchDescriptor<CachedTransitSnapshot>()).count == 1)
    }

    @Test func transitStoreFallsBackToCachedSnapshotWhenAllFeedsAreEmpty() async throws {
        let cachedStop = TransitStop(id: "stop-1", name: "Central", coordinate: Coordinate(latitude: 22.28, longitude: 114.16), provider: "KMB")
        let cachedSnapshot = TransitSnapshot(stops: [cachedStop], fetchedAt: .now)
        let container = try ModelContainer(for: CachedTransitSnapshot.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let saved = CachedTransitSnapshot(payload: try JSONEncoder.transit.encode(cachedSnapshot), fetchedAt: cachedSnapshot.fetchedAt)
        context.insert(saved)
        try context.save()

        let store = TransitStore(registry: TransitProviderRegistry(providers: [StubProvider(providerID: "KMB", snapshot: TransitSnapshot())]), client: TransitHTTPClient())
        store.attach(context: context)

        await store.refresh(force: true)

        #expect(store.lastError == "No transit feeds are reachable right now. Showing cached data when available.")
        #expect(store.snapshot.stops.count == 1)
    }

    @Test func nearbyStopsSortByDistanceAndHonorTheSearchRadius() async {
        let snapshot = TransitSnapshot(stops: [
            TransitStop(id: "near", name: "Near", coordinate: Coordinate(latitude: 22.281, longitude: 114.160), provider: "KMB"),
            TransitStop(id: "far", name: "Far", coordinate: Coordinate(latitude: 22.300, longitude: 114.180), provider: "KMB")
        ])
        let store = TransitStore(registry: TransitProviderRegistry(providers: [StubProvider(providerID: "KMB", snapshot: snapshot)]))
        let origin = CLLocationCoordinate2D(latitude: 22.28, longitude: 114.16)

        await store.refresh(force: true)

        let near = store.nearbyStops(around: origin, radius: 2_000)
        let withinOnly = store.nearbyStops(around: origin, radius: 200)

        #expect(near.first?.id == "near")
        #expect(withinOnly.count == 1)
        #expect(withinOnly.first?.id == "near")
    }

    @Test func nearbyStopIndexMatchesLinearSearchAcrossDeterministicEdgeCases() {
        var seed: UInt64 = 0xA5A5_1234_89AB_CDEF
        var stops = (0..<1_500).map { index -> TransitStop in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let latitude = -89.9 + Double(seed >> 11) / Double(1 << 53) * 179.8
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let longitude = -179.9 + Double(seed >> 11) / Double(1 << 53) * 359.8
            return TransitStop(
                id: "random-\(index)",
                name: "Random \(index)",
                coordinate: Coordinate(latitude: latitude, longitude: longitude),
                provider: "Test"
            )
        }
        stops += [
            TransitStop(id: "dateline-east", name: "Dateline east", coordinate: Coordinate(latitude: 0, longitude: 179.999), provider: "Test"),
            TransitStop(id: "dateline-west", name: "Dateline west", coordinate: Coordinate(latitude: 0, longitude: -179.999), provider: "Test"),
            TransitStop(id: "north-pole", name: "North pole", coordinate: Coordinate(latitude: 89.999, longitude: 0), provider: "Test"),
            TransitStop(id: "invalid", name: "Invalid", coordinate: Coordinate(latitude: .nan, longitude: 0), provider: "Test")
        ]
        let index = TransitNearbyStopIndex(stops: stops)
        let radii: [CLLocationDistance] = [0, -1, 1, 100, 1_500, 50_000, 500_000, 10_000_000, .infinity, .nan]
        var queries: [(CLLocationCoordinate2D, CLLocationDistance)] = [
            (CLLocationCoordinate2D(latitude: 0, longitude: 179.999), 1_500),
            (CLLocationCoordinate2D(latitude: 89.99, longitude: 45), 5_000),
            (CLLocationCoordinate2D(latitude: -90, longitude: -180), 20_000),
            (CLLocationCoordinate2D(latitude: .nan, longitude: 0), 1_500),
            (CLLocationCoordinate2D(latitude: 91, longitude: 0), 1_500)
        ]
        for queryIndex in 0..<180 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let latitude = -90 + Double(seed >> 11) / Double(1 << 53) * 180
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let longitude = -180 + Double(seed >> 11) / Double(1 << 53) * 360
            queries.append((CLLocationCoordinate2D(latitude: latitude, longitude: longitude), radii[queryIndex % radii.count]))
        }

        for (coordinate, radius) in queries {
            let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let expected = Set(stops.compactMap { stop -> String? in
                let location = CLLocation(latitude: stop.coordinate.latitude, longitude: stop.coordinate.longitude)
                return radius > 0 && origin.distance(from: location) <= radius ? stop.id : nil
            })
            let actual = Set(index.search(around: coordinate, radius: radius, stops: stops).map(\.id))
            #expect(actual == expected)
        }
    }
}

private final class MockURLProtocol: URLProtocol {
    static var response: (HTTPURLResponse, Data)?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let response = Self.response else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response.0, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.1)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
