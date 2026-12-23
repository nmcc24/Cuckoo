import Testing
import Cuckoo
@testable import CuckooMocks
import CuckooTestSources

struct OpenClassTest {
    @Test
    func openClass() throws {
        _ = MockOpenClass()
    }
}
