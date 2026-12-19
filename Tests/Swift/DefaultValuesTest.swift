@testable import Cuckoo
import Testing
@testable import CuckooMocks
@testable import CuckooTestSources

/// A mock with default values answers every unstubbed call with a default value, without a failure.
struct DefaultValuesTest {
    let quiet = MockClassForStubTesting().withEnabledDefaultValues()

    /// Collects the failures reported in its scope, so a test can check that there are none.
    private final class FailureLog: Sendable {
        private let messages = Locked<[String]>([])

        var all: [String] {
            messages.withLock { $0 }
        }

        var configuration: CuckooConfiguration {
            var configuration = CuckooConfiguration.current
            configuration.failureHandler = { failure in self.messages.withLock { $0.append(failure.message) } }
            return configuration
        }
    }

    @Test
    func unstubbedCallsRecordNoFailureAndAreStillRecorded() {
        let log = FailureLog()
        let mock = MockTestedProtocol().withEnabledDefaultValues()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.count(characters: "abc") == 0)
            mock.noReturn()
        }
        #expect(log.all.isEmpty)
        verify(mock).count(characters: "abc")
        verify(mock).noReturn()
    }

    /// A throwing member returns its default too, rather than throwing `CuckooError.unstubbedCall`.
    @Test
    func aThrowingMemberReturnsItsDefault() throws {
        let log = FailureLog()
        let mock = MockTestedProtocol().withEnabledDefaultValues()

        let value = try CuckooConfiguration.$current.withValue(log.configuration) {
            try mock.withThrows()
        }
        #expect(value == 0)
        #expect(log.all.isEmpty)
    }

    /// A throwing member whose return type has no default value throws, as a plain mock's unstubbed call does,
    /// and records why.
    @Test
    func aThrowingMemberWithoutADefaultThrows() {
        let log = FailureLog()
        let shape = MockShape().withEnabledDefaultValues()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(throws: CuckooError.unstubbedCall(method: "resized(to p0: Int) throws -> Self")) {
                try shape.resized(to: 2)
            }
        }
        #expect(log.all.count == 1)
        #expect(log.all.first?.hasPrefix("No stub for resized(to:) with (2), and its return type") == true)
    }

    /// A call from a task outside the scope the mock was created in gets that scope's default values.
    @Test(.cuckoo(defaultValues: {
        var values = DefaultValues()
        values.register(42)
        return values
    }()))
    func aDetachedCallGetsTheCreatingScopesDefaults() async {
        let mock = MockTestedProtocol().withEnabledDefaultValues()

        let count = await Task.detached { mock.count(characters: "a") }.value
        #expect(count == 42)
    }

    /// `reset` clears stubs and calls, not the mock's setup.
    @Test
    func resetKeepsThem() {
        let log = FailureLog()
        let mock = MockTestedProtocol().withEnabledDefaultValues()
        stub(mock) { stub in
            when(stub.count(characters: any())).thenReturn(1)
        }
        reset(mock)

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.count(characters: "a") == 0)
        }
        #expect(log.all.isEmpty)
    }

    @Test
    func stubsStillWin() {
        let mock = MockTestedProtocol().withEnabledDefaultValues()
        stub(mock) { stub in
            when(stub.count(characters: "a")).thenReturn(1)
        }

        #expect(mock.count(characters: "a") == 1)
        #expect(mock.count(characters: "b") == 0)
    }

    /// `createMock` can enable them before the class's initializer runs.
    @Test
    func createMockEnablesThem() {
        let log = FailureLog()
        let mock = CuckooConfiguration.$current.withValue(log.configuration) {
            createMock(MockTestedClass.self) { builder, _ in
                builder.enableDefaultValues()
                return MockTestedClass()
            }
        }

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.count(characters: "a") == 0)
        }
        #expect(log.all.isEmpty)
    }

    @Test
    func intProperty() {
        quiet.intProperty = 1
        #expect(quiet.intProperty == 0)
    }

    @Test
    func arrayProperty() {
        quiet.arrayProperty = [1]
        #expect(quiet.arrayProperty == [])
    }

    @Test
    func setProperty() {
        quiet.setProperty = Set([1])
        #expect(quiet.setProperty == Set())
    }

    @Test
    func dictionaryProperty() {
        quiet.dictionaryProperty = ["a": 1]
        #expect(quiet.dictionaryProperty == [:])
    }

    @Test
    func tuple2() {
        quiet.tuple2 = (2, 1)
        #expect(quiet.tuple2 == (0, 0))
    }

    @Test
    func tuple7() {
        quiet.tuple7 = (2, 2, 2, 2, 2, 2, 2)
        let value = quiet.tuple7
        #expect([value.0, value.1, value.2, value.3, value.4, value.5, value.6] == [0, 0, 0, 0, 0, 0, 0])
    }

    @Test
    func tupleWithOptionalAndArray() {
        quiet.tupleWithOptionalAndArray = (2, "B", [2])
        let value = quiet.tupleWithOptionalAndArray
        #expect(value.0 == 0)
        #expect(value.1 == nil)
        #expect(value.2 == [])
    }

    @Test
    func intFunction() {
        quiet.intProperty = 1
        #expect(quiet.intFunction() == 0)
    }

    @Test
    func arrayFunction() {
        quiet.arrayProperty = [1]
        #expect(quiet.arrayFunction() == [])
    }

    @Test
    func setFunction() {
        quiet.setProperty = Set([1])
        #expect(quiet.setFunction() == Set())
    }

    @Test
    func dictionaryFunction() {
        quiet.dictionaryProperty = ["a": 1]
        #expect(quiet.dictionaryFunction() == [:])
    }

    @Test
    func voidFunction() {
        // Test for crash
        quiet.voidFunction()
    }
}
