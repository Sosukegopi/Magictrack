import MagicTrackCore
import MagicTrackTestKit

/// Aggregates every MagicTrackCore test suite for `MagicTrackTestRunner`.
public enum MagicTrackCoreTestSuite {
    public static func allSuites() -> [TestSuite] {
        var suites: [TestSuite] = []
        suites += CoreTypesTests.suites()                 // architect (Phase A)
        suites += ZoneLayoutTests.suites()                // touch-engine (Phase B)
        suites += GestureEngineTests.suites()             // touch-engine (Phase B)
        suites += PointCloudRecognizerTests.suites()      // touch-engine (Phase B)
        suites += PresetGesturesTests.suites()            // touch-engine (Phase B)
        suites += RateLimiterTests.suites()               // touch-engine (Phase B)
        suites += ConfigStoreTests.suites()               // security (Phase B)
        suites += ReplayTests.suites()                    // touch-engine (Phase B)
        suites += CoreCoverageTests.suites()              // tester-core (Phase C)
        return suites
    }
}
