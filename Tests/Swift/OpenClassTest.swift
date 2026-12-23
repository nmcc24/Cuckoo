import Testing
import Cuckoo
import CuckooTestSources

struct OpenClassTest {
    @Test
    func openClass() throws {
        _ = MockOpenClass()
    }
}
