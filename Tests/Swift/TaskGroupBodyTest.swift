import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// Mocks used from the body of a task group, rather than from its child tasks. The Swift runtime of iOS 17,
/// macOS 14, tvOS 17 and watchOS 10 traps on a synchronous task-local binding there, which these crashed on before
/// the runtime bound its own values in a thread-local on those systems. Newer systems never trapped, so these tests
/// guard the fix only when run on one of the older ones.
///
/// The suite's default values make its mocks keep the defaults of the scope they were created in, so a default
/// implementation runs inside a binding of them, which it skips when there are none.
@Suite(.cuckoo(defaultValues: fortyTwoDefaults))
struct TaskGroupBodyTests {
    /// Matching a stub, capturing an argument and verifying, before and after adding a child task.
    @Test
    func stubCaptureAndVerify() async {
        let mock = MockSendableService()
        stub(mock) { stub in
            when(stub.load()).thenReturn("a")
            when(stub.value(for: any())).thenReturn(1)
        }
        let captor = ArgumentCaptor<String>()

        let sum = await withTaskGroup(of: Int.self) { group in
            let key = await mock.load()
            group.addTask { 10 }
            let value = mock.value(for: key)
            group.addTask { value }
            verify(mock).value(for: captor.capture())
            return await group.reduce(0, +)
        }

        #expect(sum == 11)
        #expect(captor.value == "a")
    }

    /// An unstubbed call answers with the scope's default value and reports the failure, and a default
    /// implementation gets the mock's default values, sync and async.
    @Test
    func unstubbedCallAndDefaultImplementation() async {
        let failures = Locked(0)
        let configuration = CuckooConfiguration(defaultValues: fortyTwoDefaults) { _ in
            failures.withLock { $0 += 1 }
        }
        let unstubbed = MockTestedProtocol()
        let withDefault = MockTestedProtocol()
        withDefault.enableDefaultImplementation(MockTestedProtocol().withEnabledDefaultValues())

        let counts = await CuckooConfiguration.$current.withValue(configuration) {
            await withTaskGroup(of: Int.self) { group in
                (unstubbed.count(characters: "a"), withDefault.count(characters: "a"), await withDefault.asyncProperty)
            }
        }

        #expect(counts.0 == 42)
        #expect(counts.1 == 42)
        #expect(counts.2 == 42)
        #expect(failures.withLock { $0 } == 1)
    }

    @Test
    func createMock() async {
        let mock = await withTaskGroup(of: Void.self) { _ in
            Cuckoo.createMock(MockTestedClass.self) { _, stub in
                when(stub.readOnlyProperty.get).thenReturn("a")
                return MockTestedClass()
            }
        }

        #expect(mock.readOnlyProperty == "a")
    }

    /// The `async` `withStaticStubs` doesn't trap there, unlike the synchronous one.
    @Test
    func asyncStaticStubsScope() async {
        let count = await withTaskGroup(of: Void.self) { _ in
            // An async closure, or the synchronous overload is picked.
            await withStaticStubs { () async -> Int in
                stub(MockStaticFactory.self) { stub in
                    when(stub.count.get).thenReturn(3)
                }
                return MockStaticFactory.count
            }
        }

        #expect(count == 3)
    }
}

/// At file level: a static of the suite named in its own `@Suite` attribute is a circular reference.
private let fortyTwoDefaults: DefaultValues = {
    var values = DefaultValues()
    values.register(42)
    return values
}()
