import Cuckoo
import Testing
@testable import CuckooMocks
@testable import CuckooTestSources

/// A non-escaping `@isolated(any)` closure is recorded as a placeholder, which `any()` matches, and a `then`
/// closure receives the closure itself.
struct IsolatedAnyClosureTest {
    private static var supported: Bool {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, *) { true } else { false }
    }

    @Test(.enabled(if: supported))
    func stubsVerifiesAndCallsTheClosure() async {
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, *) else { return }
        let mock = MockIsolatedAnyRunner()
        stub(mock) { stub in
            when(stub.run(any())).then { operation in await operation() + 1 }
        }

        #expect(await mock.run { 41 } == 42)
        verify(mock).run(any())
    }

    @Test(.enabled(if: supported))
    func thenReturnNeedsNoCall() async {
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, *) else { return }
        let mock = MockIsolatedAnyRunner()
        stub(mock) { stub in
            when(stub.run(any())).thenReturn(7)
        }

        #expect(await mock.run { 0 } == 7)
        verify(mock, times(1)).run(any())
    }
}
