import MagicTrackCore
import MagicTrackPlatform
import MagicTrackTestKit

/// Aggregates every MagicTrackPlatform test suite for `MagicTrackTestRunner`.
public enum MagicTrackPlatformTestSuite {
    public static func allSuites() -> [TestSuite] {
        var suites: [TestSuite] = []
        suites += MultitouchPlatformTests.suites()        // touch-engine (Phase B)
        suites += SystemControlTests.suites()             // system-control (Phase B)
        suites += SecurityPlatformTests.suites()          // security (Phase B)
        suites += PlatformCoverageTests.suites()          // tester-platform (Phase C)
        return suites
    }
}
