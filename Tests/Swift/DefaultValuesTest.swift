@testable import Cuckoo
import Testing
@testable import CuckooMocks
@testable import CuckooTestSources

/// A mock with default values answers every unstubbed call with the default value the test injected, without a
/// failure. The suite injects them.
@Suite(.cuckoo(defaultValues: .injected))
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
            #expect(mock.count(characters: "abc") == 7)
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
        #expect(value == 7)
        #expect(log.all.isEmpty)
    }

    /// A throwing member whose return type has no injected default throws, as a plain mock's unstubbed call does,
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
        #expect(log.all.first?.hasPrefix("No stub for resized(to:) with (2).\n") == true)
        #expect(log.all.first?.hasSuffix("The mock's default values have none injected for MockShape. Inject one with the `.cuckoo(defaultValues:)` trait or `DefaultValueRegistry`, or stub the call.") == true)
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
            #expect(mock.count(characters: "a") == 7)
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
        #expect(mock.count(characters: "b") == 7)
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
            #expect(mock.count(characters: "a") == 7)
        }
        #expect(log.all.isEmpty)
    }

    @Test
    func intProperty() {
        quiet.intProperty = 1
        #expect(quiet.intProperty == 7)
    }

    @Test
    func collectionProperties() {
        quiet.arrayProperty = [1]
        quiet.setProperty = Set([1])
        quiet.dictionaryProperty = ["a": 1]
        #expect(quiet.arrayProperty == [7])
        #expect(quiet.setProperty == Set([7]))
        #expect(quiet.dictionaryProperty == ["k": 7])
    }

    /// A tuple is injected as a whole, as any other type.
    @Test
    func tupleProperty() {
        quiet.tuple2 = (2, 1)
        #expect(quiet.tuple2 == (3, 4))
    }

    @Test
    func functions() {
        #expect(quiet.intFunction() == 7)
        #expect(quiet.arrayFunction() == [7])
        #expect(quiet.setFunction() == Set([7]))
        #expect(quiet.dictionaryFunction() == ["k": 7])
    }

    /// `Void` needs no injected value.
    @Test
    func voidFunction() {
        quiet.voidFunction()
    }

    /// A value Cuckoo guesses could be what the real code returns, so a type nothing injected fails the test as a
    /// plain mock's unstubbed call does, then gets the guessed value so the test goes on.
    @Test
    func aTypeNothingInjectedFailsAndGetsTheGuessedValue() {
        let log = FailureLog()

        let value = CuckooConfiguration.$current.withValue(log.configuration) {
            quiet.tupleWithOptionalAndArray
        }
        // The tuple's elements are each looked up as an unstubbed call's are: the injected `Int` and `[Int]`, and a
        // guess for the `String?`.
        #expect(value.0 == 7 && value.1 == nil && value.2 == [7])
        #expect(log.all.count == 1)
        // The same failure a plain mock's call records, which lists the stubs, then what to inject.
        #expect(log.all.first?.hasPrefix("No stub for the getter of tupleWithOptionalAndArray.\nThe mock has no stub for") == true)
        #expect(log.all.first?.contains("The mock's default values have none injected for (Int, Optional<String>, Array<Int>).") == true)
    }

    /// An injected `nil` is a value like any other: an optional answers with it silently.
    @Test(.cuckoo(defaultValues: {
        var values = DefaultValues()
        values.register(Int?.none)
        return values
    }()))
    func anInjectedNilIsReturnedSilently() {
        let log = FailureLog()
        let mock = MockTestedProtocol().withEnabledDefaultValues()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.optionalProperty == nil)
        }
        #expect(log.all.isEmpty)
    }

    /// An unfinished stub is a mistake in the test, which the default values don't hide.
    @Test
    func anUnfinishedStubStillFails() {
        let log = FailureLog()
        let mock = MockTestedProtocol().withEnabledDefaultValues()
        stub(mock) { stub in
            _ = when(stub.count(characters: "a"))
        }

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.count(characters: "a") == 7)
        }
        #expect(log.all.first?.hasPrefix("The stub that matches count(characters:) with (\"a\") has no answer.") == true)
    }

    /// A throwing member of a type nothing injected throws, as a plain mock's does.
    @Test
    func aThrowingMemberOfATypeNothingInjectedThrows() {
        let log = FailureLog()
        // Created and called outside the suite's injected values.
        var configuration = log.configuration
        configuration.defaultValues = DefaultValues()

        CuckooConfiguration.$current.withValue(configuration) {
            let mock = MockTestedProtocol().withEnabledDefaultValues()
            #expect(throws: CuckooError.unstubbedCall(method: "withThrows() throws -> Int")) {
                try mock.withThrows()
            }
        }
        #expect(log.all.count == 1)
    }
}

private extension DefaultValues {
    /// The values these tests inject.
    static let injected: DefaultValues = {
        var values = DefaultValues()
        values.register(7)
        values.register([7])
        values.register(Set([7]))
        values.register(["k": 7])
        values.register((Int8(3), UInt8(4)))
        return values
    }()
}
