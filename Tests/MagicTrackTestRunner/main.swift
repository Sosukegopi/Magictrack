import Foundation
import MagicTrackCoreTests
import MagicTrackPlatformTests
import MagicTrackTestKit

var filter: String?
let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--filter"), idx + 1 < args.count {
    filter = args[idx + 1]
}

let allSuites = MagicTrackCoreTestSuite.allSuites() + MagicTrackPlatformTestSuite.allSuites()
let exitCode = TestRunner.run(suites: allSuites, filter: filter)
exit(exitCode)
