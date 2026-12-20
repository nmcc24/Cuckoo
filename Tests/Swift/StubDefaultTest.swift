import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// An unstubbed call returning a protocol the module mocks records its failure and answers with a new mock of the
/// protocol with default values, so the test goes on.
struct StubDefaultTest {
    /// Collects the failures reported in its scope, so a test can check them without failing.
    private final class FailureLog: Sendable {
        private let messages = Locked<[String]>([])

        var all: [String] {
            messages.withLock { $0 }
        }

        /// The current configuration, reporting its failures here.
        var configuration: CuckooConfiguration {
            var configuration = CuckooConfiguration.current
            configuration.failureHandler = { failure in self.messages.withLock { $0.append(failure.message) } }
            return configuration
        }
    }

    private struct NamedPart: Part {
        let name: String

        func weight() -> Int { 1 }
    }

    @Test
    func anUnstubbedCallReturnsTheProtocolsMock() {
        let log = FailureLog()
        let mock = MockAssembly()

        CuckooConfiguration.$current.withValue(log.configuration) {
            let spare = mock.spare()
            #expect(spare is MockPart)
            // The mock does nothing. Nothing injected its members' types, so they fail too, then return guesses.
            #expect(spare.name == "" && spare.weight() == 0)
            #expect(mock.part is MockPart)
            // Each call gets a new one.
            #expect(mock.spare() as AnyObject !== spare as AnyObject)
        }
        #expect(log.all.count == 5)
        #expect(log.all.first?.hasPrefix("No stub for spare().") == true)
        verify(mock, times(2)).spare()
    }

    @Test
    func asyncMembersAndClassMocksReturnItToo() async {
        let log = FailureLog()
        let mock = MockAssembly()
        let workbench = MockWorkbench()

        await CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(await mock.fetched() is MockPart)
            #expect(workbench.part() is MockPart)
        }
        #expect(log.all.count == 2)
    }

    /// The mock of a `@MainActor` protocol is created wherever the calling mock is called. The test injects an `Int`,
    /// so the gauge answers its reading without a failure.
    @Test(.cuckoo(defaultValues: .zeros))
    func aMainActorProtocolsMockIsCreatedOffTheMainActor() async {
        let log = FailureLog()
        let mock = MockAssembly()

        let gauge = CuckooConfiguration.$current.withValue(log.configuration) {
            mock.gauge()
        }
        #expect(gauge is MockGauge)
        #expect(await gauge.reading() == 0)
        #expect(log.all.count == 1)
    }

    @Test
    func optionalsAndArraysKeepTheirOwnDefaults() {
        let log = FailureLog()
        let mock = MockAssembly()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.optionalPart() == nil)
            #expect(mock.parts().isEmpty)
        }
        #expect(log.all.count == 2)
    }

    /// A throwing member has a way to say it isn't stubbed, so it doesn't answer with a mock.
    @Test
    func aThrowingMemberStillThrows() {
        let log = FailureLog()
        let mock = MockAssembly()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(throws: CuckooError.unstubbedCall(method: "checked() throws -> any Part")) {
                try mock.checked()
            }
        }
        #expect(log.all.count == 1)
    }

    @Test
    func aRegisteredDefaultWinsOverTheMock() {
        let log = FailureLog()
        let mock = MockAssembly()
        var configuration = log.configuration
        configuration.defaultValues.register(for: (any Part).self) { NamedPart(name: "registered") }

        CuckooConfiguration.$current.withValue(configuration) {
            #expect(mock.spare().name == "registered")
            #expect(mock.part.name == "registered")
        }
        #expect(log.all.count == 2)
    }

    @Test(.cuckoo(defaultValues: {
        var values = DefaultValues()
        values.register(for: (any Part).self) { NamedPart(name: "trait") }
        return values
    }()))
    func aDefaultFromTheTraitWinsToo() {
        let log = FailureLog()
        let mock = MockAssembly()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(mock.spare().name == "trait")
        }
        #expect(log.all.count == 1)
    }

    @Test
    func aStubbedCallReturnsItsStubbedValue() {
        let mock = MockAssembly()
        stub(mock) { stub in
            when(stub.spare()).thenReturn(NamedPart(name: "stubbed"))
        }

        #expect(mock.spare().name == "stubbed")
    }

    private struct IntCrate: Crate {
        func first() -> Int? { 1 }

        func unpack(_ count: inout Int) -> any Part {
            count += 1
            return NamedPart(name: "real")
        }
    }

    /// A member the mock can't forward to its default implementation records the failure and answers with the mock:
    /// one taking `Self`, and an `inout` one a type eraser stands in for.
    @Test
    func anUnforwardableMemberReturnsItToo() {
        let log = FailureLog()
        let fitting = MockFitting()
        fitting.enableDefaultImplementation(MockFitting().withEnabledDefaultValues())
        let crate = MockCrate<Int>()
        crate.enableDefaultImplementation(IntCrate())
        var count = 1

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(fitting.adapter(to: fitting) is MockPart)
            #expect(crate.first() == 1)
            #expect(crate.unpack(&count) is MockPart)
        }
        #expect(count == 1)
        #expect(log.all.count == 2)
        #expect(log.all.allSatisfy { $0.contains("can't forward") })
    }

    /// A mock with default values answers silently only with an injected value. For a protocol nothing injected, it
    /// fails as a plain mock does, then returns the protocol's mock, so the test goes on.
    @Test
    func aMockWithDefaultValuesFailsThenReturnsMocksToo() {
        let log = FailureLog()
        let assembly = MockAssembly().withEnabledDefaultValues()

        CuckooConfiguration.$current.withValue(log.configuration) {
            #expect(assembly.spare() is MockPart)
            #expect(assembly.part is MockPart)
            #expect(assembly.optionalPart() == nil)
            #expect(MockWorkbench().withEnabledDefaultValues().part() is MockPart)
        }
        #expect(log.all.count == 4)
        #expect(log.all.allSatisfy { $0.contains("The mock's default values have none injected for") })

        var configuration = log.configuration
        configuration.defaultValues.register(for: (any Part).self) { NamedPart(name: "registered") }
        CuckooConfiguration.$current.withValue(configuration) {
            #expect(assembly.spare().name == "registered")
        }
        #expect(log.all.count == 4)
    }
}
