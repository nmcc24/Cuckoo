import Foundation
import Testing
@testable import CuckooTestSources

// `Cuckoofile.toml` excludes `ExcludedTestClass`, so no mock is generated for it, while `IncludedTestClass` gets one.
struct ExcludedStubTest {
    @Test
    func classAvailability() {
        _ = ExcludedTestClass()

        #expect(NSClassFromString("CuckooTestSources.ExcludedTestClass") != nil)
        #expect(NSClassFromString("CuckooTests.MockExcludedTestClass") == nil)
        // The mocks' module is the test target, where the included class's mock is found.
        #expect(NSClassFromString("CuckooTests.MockIncludedTestClass") != nil)
        _ = IncludedTestClass()
        _ = MockIncludedTestClass()
    }

    @Test
    func protocolAvailability() {
        _ = MockIncludedProtocol()

        #expect(NSClassFromString("CuckooTests.MockExcludedProtocol") == nil)
    }
}
