// PerfBudget — wall-clock performance budgets that hold on the developer's Mac and stretch on shared CI runners
// (the same file in every package that has one; test targets cannot share code across packages).

import Foundation

/// Scales a wall-clock performance budget. A budget is what the code must meet on the developer's Mac, and it is
/// enforced there unchanged. GitHub's shared macOS runners (`CI=true`, set by GitHub Actions) run the same debug
/// build about twice as slowly and stall under `swift test --parallel`, so there each budget is multiplied by
/// `ciFactor`. A regression bigger than that still fails on CI, and any regression fails locally. Coverage
/// instrumentation is not a factor: measured locally it adds nothing that matters to these loops.
enum PerfBudget {
    /// How much a CI runner may exceed the local budget: about 2x measured (10 000 template renders took 1.2 s on
    /// an M-series Mac and 2.35 s on a runner), plus headroom for the stalls of a shared machine.
    static let ciFactor = 3

    /// 1 on the developer's Mac, `ciFactor` when the `CI` environment variable is `true`.
    static let scale = ProcessInfo.processInfo.environment["CI"] == "true" ? ciFactor : 1

    /// `budget` as enforced on this machine.
    static func scaled(_ budget: Duration) -> Duration {
        budget * scale
    }
}
