# Hong Kong Transit Engineering Vocabulary

## 1. Architecture and structural primitives
- **Provider adapter contract**: Require each adapter to identify its provider, declare its endpoints, fetch a typed snapshot, and normalize provider data before merge. (replaces vague phrase: "support more feeds")
- **Endpoint catalog**: Keep each feed URL, operator, transport mode, purpose, and refresh cadence in one inspectable registry. (replaces vague phrase: "organize data sources")
- **Decode boundary**: Decode each upstream payload into provider-local types before mapping it into the shared transit model. (replaces vague phrase: "parse feeds")
- **Snapshot merge key**: Merge stops, routes, arrivals, and alerts by their stable domain identifiers rather than array position or display text. (replaces vague phrase: "combine feed data")
- **Feed-health state machine**: Represent each provider as healthy, stale, unavailable, or unknown and retain the reason for a failed refresh. (replaces vague phrase: "track service health")
- **Refresh cadence**: Assign refresh intervals per endpoint so slowly changing stop catalogs are not polled at real-time schedule frequency. (replaces vague phrase: "refresh data regularly")
- **Cache hydration path**: Load the last persisted successful snapshot before presenting an empty offline state. (replaces vague phrase: "work offline")
- **Geospatial cell index**: Bucket validated stop coordinates into geographic cells to shortlist nearby candidates without scanning the whole catalog. (replaces vague phrase: "find nearby stops quickly")
- **Core Location distance refinement**: Apply exact distance checks and radius filtering to cell-index candidates before sorting results for the map. (replaces vague phrase: "rank nearby stops")
- **On-device location boundary**: Use location only for local sorting and map centering, and keep coordinates out of transit-feed requests and persisted snapshots. (replaces vague phrase: "respect location privacy")

## 2. Failure modes and anti-patterns to ban
- **Silent provider suppression**: Do not discard a failed adapter result without returning an unavailable feed status and an actionable message. (replaces vague phrase: "handle feed errors")
- **Payload schema drift**: Treat missing, renamed, or type-changed feed fields as decode-contract failures instead of silently substituting fabricated values. (replaces vague phrase: "deal with upstream changes")
- **Coordinate-string coercion**: Reject nonnumeric or out-of-range latitude and longitude values before constructing a stop coordinate. (replaces vague phrase: "validate map locations")
- **Provider-scoped ID collision**: Do not assume identifiers from different operators share a namespace unless the canonical key includes the provider. (replaces vague phrase: "deduplicate stops")
- **Nondeterministic merge winner**: Do not let unordered dictionary iteration decide which conflicting stop, route, or arrival is displayed. (replaces vague phrase: "merge updates")
- **Stale-feed misclassification**: Do not label an old response healthy merely because its latest network request succeeded. (replaces vague phrase: "show current service status")
- **Retry amplification**: Bound attempts and exponential delay per request so an unavailable public endpoint is not flooded by synchronized retries. (replaces vague phrase: "retry transient failures")
- **All-feed barrier**: Do not make successful operators wait indefinitely for one slow provider before exposing already-fetched transit data. (replaces vague phrase: "load all operators")
- **Antimeridian pruning miss**: Do not let a longitude cell range crossing ±180 degrees exclude stops that are physically adjacent across the date line. (replaces vague phrase: "search around the world")
- **Permission-gated data coupling**: Do not block route, alert, or cached-stop browsing when location permission is denied. (replaces vague phrase: "support location access")

## 3. Quality metrics and verification primitives
- **Adapter fixture coverage**: Exercise each provider decoder with representative saved payloads, including documented optional and missing fields. (replaces vague phrase: "test data parsing")
- **HTTP status rejection**: Assert that non-2xx and non-HTTP responses become explicit feed failures rather than decoded empty snapshots. (replaces vague phrase: "check network handling")
- **Decode contract coverage**: Verify required fields, provider coding keys, date formats, and malformed-value errors against fixtures. (replaces vague phrase: "test provider formats")
- **Snapshot uniqueness invariant**: Assert that merging snapshots leaves at most one item for each domain key and selects the intended newer value. (replaces vague phrase: "check merged results")
- **Cached-fallback assertion**: Simulate all feeds failing and verify the prior persisted snapshot remains visible with a clear stale-data message. (replaces vague phrase: "test offline behavior")
- **Provider failure visibility**: Verify every failed provider remains represented in health output with its error and consecutive-failure count. (replaces vague phrase: "check service errors")
- **Indexed-vs-linear parity**: Compare indexed nearby-stop results with a full distance scan over reproducibly generated coordinates and query radii. (replaces vague phrase: "test map search")
- **Geographic edge matrix**: Include poles, invalid coordinates, zero and non-finite radii, and date-line-crossing queries in spatial tests. (replaces vague phrase: "cover edge cases")
- **Seeded case reproducibility**: Fix and report pseudo-random seeds so a failing spatial case can be recreated from the same inputs. (replaces vague phrase: "make tests repeatable")
- **Nearby-query latency budget**: Measure median and tail latency at a stated stop count and radius, and compare against the linear-scan baseline. (replaces vague phrase: "check search speed")

## 4. Craft and polish techniques that separate top-1% work from median output
- **Provider-local decoding**: Keep payload structs and field aliases next to the adapter that owns the feed instead of leaking wire formats into views. (replaces vague phrase: "keep code organized")
- **Explicit CodingKeys**: Declare snake-case or operator-specific field mappings so feed contracts are visible and reviewable at the decode site. (replaces vague phrase: "map fields correctly")
- **Typed provider errors**: Preserve whether a refresh failed from transport, HTTP response, or decoding so UI status and retry policy can respond differently. (replaces vague phrase: "show useful errors")
- **Source provenance retention**: Carry operator identity and source endpoint through normalized results so conflicts and support reports can be traced upstream. (replaces vague phrase: "make data traceable")
- **Partial-feed composition**: Render successful operators when another feed fails, while surfacing each operator's health independently. (replaces vague phrase: "keep the app useful")
- **Idempotent cache persistence**: Replace or update the cached snapshot by its stable record identity instead of inserting duplicates on every refresh. (replaces vague phrase: "save transit data")
- **Candidate pruning before distance calculation**: Use the geographic cell index to limit Core Location distance calculations to cells intersecting the requested radius. (replaces vague phrase: "speed up stop lookup")
- **Freshness-aware ETA labeling**: Distinguish a predicted arrival from the time it was observed and make stale schedule data visible to riders. (replaces vague phrase: "display arrival times")
- **Permission-minimal discovery**: Offer route and stop search without location permission, and request location only for explicitly location-ranked results. (replaces vague phrase: "make discovery easy")
- **Cold-start cache rendering**: Present persisted stops and arrivals before remote refresh completes, then reconcile them with newly fetched provider snapshots. (replaces vague phrase: "improve startup")
