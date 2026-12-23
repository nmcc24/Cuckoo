import Testing
import Cuckoo
@testable import CuckooTestSources
@testable import CuckooPluginTestSources

/// This target's mocks are every Cuckoofile module's in one file, which merges the imports of all their
/// sources: a name one import declares, such as SwiftUI's `Namespace`, mustn't make a same-named source type
/// ambiguous. That it compiles is most of the test; the runtime suite covers the mocks' behaviour.
struct SingleFileMocksTests {
    @Test
    func mocksOfEveryModuleWork() {
        let greeter = MockGreeter()
        stub(greeter) { stub in
            when(stub.greet(any())).thenReturn("Hello")
        }
        let tested = MockTestedProtocol()
        stub(tested) { stub in
            when(stub.readOnlyProperty.get).thenReturn("value")
        }

        #expect(greeter.greet("Ada") == "Hello")
        #expect(tested.readOnlyProperty == "value")
        verify(greeter).greet(equal(to: "Ada"))
    }
}
