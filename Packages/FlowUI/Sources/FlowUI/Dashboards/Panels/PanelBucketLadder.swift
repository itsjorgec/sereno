import FlowEngine
import FlowStore
import Foundation

/// One panel refresh as the dashboard keeps it: the result and the `:bucket_seconds` it was bound with
/// (D-119 note 2026-11-14).
public struct PanelQueryRun: Sendable, Hashable {
    public var result: QueryResult
    /// The `:bucket_seconds` value the kept result was bound with.
    public var bucketSeconds: Int
    /// The span's own rung (`TimeBucket.seconds(forSpan:)`).
    public var defaultBucketSeconds: Int

    public init(result: QueryResult, bucketSeconds: Int, defaultBucketSeconds: Int) {
        self.result = result
        self.bucketSeconds = bucketSeconds
        self.defaultBucketSeconds = defaultBucketSeconds
    }

    /// A run that bound the span's own bucket (previews and tests that never climb).
    public init(result: QueryResult, parameters: PanelQueryParameters) {
        self.init(
            result: result, bucketSeconds: parameters.bucketSeconds, defaultBucketSeconds: parameters.bucketSeconds
        )
    }

    /// The bucket the footer names: set only when the statement uses `:bucket_seconds` and the kept rung is
    /// coarser than the span's.
    public var coarserBucket: Int? {
        usesBucket && bucketSeconds > defaultBucketSeconds ? bucketSeconds : nil
    }

    var usesBucket: Bool {
        result.parameterNames.contains(":bucket_seconds")
    }

    /// The footer and preview text for ``coarserBucket``: "30-min buckets".
    public var bucketNote: String? {
        coarserBucket.map(TimeBucket.label)
    }
}

/// Coarser buckets instead of a truncated chart (D-119 note 2026-11-14): a statement that names `:bucket_seconds`
/// and comes back truncated runs again one rung up, at most ``TimeBucket/extraRungs`` above the span's own,
/// inside one refresh's deadline budget; the first result that is not truncated is kept, else the last one that
/// answered. A statement without `:bucket_seconds` runs once.
enum PanelBucketLadder {
    /// - Parameters:
    ///   - parameters: the run's parameters; their `bucketSeconds` is the span's own rung.
    ///   - remembered: the rung that worked on an earlier refresh of this panel, tried first.
    ///   - budget: the whole refresh's deadline (`Dashboard.panelDeadline`); each query gets what is left.
    ///   - clock: measures the queries (tests pass a clock their query advances).
    nonisolated static func run(
        _ panel: Panel,
        parameters: PanelQueryParameters,
        startingAt remembered: Int? = nil,
        budget: Duration,
        clock: any Clock<Duration>,
        query: PanelRunner.Query
    ) async throws -> PanelQueryRun {
        let base = parameters.bucketSeconds
        let ceiling = TimeBucket.ceiling(from: base)
        var bound = parameters
        if let remembered, remembered > base, remembered <= ceiling {
            bound.bucketSeconds = remembered
        }
        var spent = Duration.zero
        var kept: PanelQueryRun?
        while true {
            var answer: Result<QueryResult, any Error> = .failure(CancellationError())
            let deadline = budget - spent
            let attempt = bound
            spent += await clock.measure {
                do {
                    answer = try await .success(query(panel, attempt, deadline))
                } catch {
                    answer = .failure(error)
                }
            }
            switch answer {
            case let .success(result):
                kept = PanelQueryRun(result: result, bucketSeconds: attempt.bucketSeconds, defaultBucketSeconds: base)
            case let .failure(error):
                // The first query's failure is the panel's; a later rung's (the budget ran out) keeps the last.
                guard let kept, !(error is CancellationError) else { throw error }
                return kept
            }
            guard let current = kept else { throw CancellationError() }
            guard current.result.isTruncated, current.usesBucket, spent < budget,
                  let next = TimeBucket.coarser(than: attempt.bucketSeconds), next <= ceiling
            else { return current }
            try Task.checkCancellation()
            bound.bucketSeconds = next
        }
    }
}
