import Testing
import Cuckoo
@testable import CuckooMocks
import CuckooTestSources // not @testable

struct OpenClassTest {
    @Test
    func openClass() throws {
        _ = MockOpenClass()
    }
}
