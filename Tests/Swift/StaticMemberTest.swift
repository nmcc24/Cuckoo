import Testing
@testable import Cuckoo
@testable import CuckooMocks
@testable import CuckooTestSources

/// Stubbing and verifying static and class members. Each test gets its own registry from the `.cuckoo()` trait.
@Suite(.cuckoo(defaultValues: .zeros))
struct StaticMemberTests {
    private enum TestError: Error {
        case failed
    }

    @Test
    func staticMethodsAndProperties() async throws {
        stub(MockStaticFactory.self) { stub in
            when(stub.make()).then { MockStaticFactory() }
            when(stub.count.get).thenReturn(3)
            when(stub.count.set(any())).thenDoNothing()
            when(stub.name.get).thenReturn("factory")
            when(stub["a"].get).thenReturn(1)
            when(stub.load(id: 1)).thenReturn("one")
            when(stub.load(id: 2)).thenThrow(TestError.failed)
        }

        _ = MockStaticFactory.make()
        MockStaticFactory.count = 4
        #expect(MockStaticFactory.count == 3)
        #expect(MockStaticFactory.name == "factory")
        #expect(MockStaticFactory["a"] == 1)
        #expect(try await MockStaticFactory.load(id: 1) == "one")
        await #expect(throws: TestError.self) { try await MockStaticFactory.load(id: 2) }

        verify(MockStaticFactory.self).make()
        verify(MockStaticFactory.self).count.set(4)
        verify(MockStaticFactory.self).count.get()
        verify(MockStaticFactory.self)["a"].get()
        verify(MockStaticFactory.self, times(2)).load(id: any())
    }

    /// The type's static members answer unstubbed calls with the injected default values, without a failure, in this
    /// test only.
    @Test(.cuckoo(defaultValues: {
        var values = DefaultValues()
        values.register(11)
        values.register("eleven")
        return values
    }()))
    func staticDefaultValues() async throws {
        let log = Locked<[String]>([])
        var configuration = CuckooConfiguration.current
        configuration.failureHandler = { failure in log.withLock { $0.append(failure.message) } }
        MockStaticFactory.enableDefaultValues()
        stub(MockStaticFactory.self) { stub in
            when(stub.name.get).thenReturn("stubbed")
        }

        let (count, name, subscripted, loaded) = try await CuckooConfiguration.$current.withValue(configuration) {
            let loaded = try await MockStaticFactory.load(id: 1)
            return (MockStaticFactory.count, MockStaticFactory.name, MockStaticFactory["a"], loaded)
        }
        #expect(count == 11)
        #expect(name == "stubbed")
        #expect(subscripted == 11)
        #expect(loaded == "eleven")
        #expect(log.withLock { $0 }.isEmpty)
        verify(MockStaticFactory.self).count.get()
    }

    /// The static switch doesn't quiet the type's instances, nor an instance's switch the static members.
    @Test
    func staticAndInstanceDefaultValuesAreSeparate() {
        MockStaticFactory.enableDefaultValues()
        let quiet = MockStaticFactory().withEnabledDefaultValues()
        withKnownIssue {
            _ = MockStaticFactory().build()
        }
        #expect(MockStaticFactory.count == 0)
        #expect(quiet.build() == 0)
    }

    /// An instance's switch doesn't quiet the type's static members either.
    @Test
    func anInstancesDefaultValuesLeaveStaticMembersUnquiet() {
        let quiet = MockStaticFactory().withEnabledDefaultValues()
        #expect(quiet.build() == 0)
        withKnownIssue {
            _ = MockStaticFactory.count
        }
    }

    /// For a type nothing injected, the type's static default values fail as a plain call does, then return the
    /// guess.
    @Test
    func staticDefaultValuesOfATypeNothingInjectedFail() {
        let log = Locked<[String]>([])
        var configuration = CuckooConfiguration(failureHandler: { failure in log.withLock { $0.append(failure.message) } })
        configuration.defaultValues = DefaultValues()
        let count = CuckooConfiguration.$current.withValue(configuration) {
            withStaticStubs {
                MockStaticFactory.enableDefaultValues()
                return MockStaticFactory.count
            }
        }
        #expect(count == 0)
        #expect(log.withLock { $0 }.count == 1)
        #expect(log.withLock { $0 }.first?.contains("The mock's default values have none injected for Int.") == true)
    }

    /// Another test's static members fail as unstubbed: default values belong to the test that enabled them.
    @Test
    func staticDefaultValuesStayInTheirTest() {
        withKnownIssue {
            _ = MockStaticFactory.count
        }
    }

    @Test
    func staticStubsDontReachInstances() {
        let mock = MockStaticFactory()
        stub(MockStaticFactory.self) { stub in
            when(stub.name.get).thenReturn("static")
        }
        stub(mock) { stub in
            when(stub.build()).thenReturn(5)
        }

        #expect(mock.build() == 5)
        #expect(MockStaticFactory.name == "static")
        verify(mock).build()
        verifyNoMoreInteractions(mock)
        verify(MockStaticFactory.self).name.get()
        verifyNoMoreInteractions(MockStaticFactory.self)
    }

    @Test
    func classMembersCallTheRealImplementation() {
        stub(MockStaticMembersClass.self) { stub in
            when(stub.version.get).thenReturn(7)
            when(stub.describe(1)).thenReturn("stubbed")
            when(stub.describe(2)).thenCallRealImplementation()
        }

        #expect(MockStaticMembersClass.version == 7)
        #expect(MockStaticMembersClass.describe(1) == "stubbed")
        #expect(MockStaticMembersClass.describe(2) == "real 2")
        #expect(MockStaticMembersClass.notMocked() == 0)
        verify(MockStaticMembersClass.self, times(2)).describe(any())
    }

    @Test
    func genericProtocolStaticMember() {
        stub(MockGenericStaticFactory<Int>.self) { stub in
            when(stub.make()).thenReturn(42)
        }

        #expect(MockGenericStaticFactory<Int>.make() == 42)
        verify(MockGenericStaticFactory<Int>.self).make()
    }

    @Test
    func resetClearsStaticStubsAndCalls() {
        stub(MockStaticFactory.self) { stub in
            when(stub.name.get).thenReturn("before")
        }
        stub(MockStaticMembersClass.self) { stub in
            when(stub.version.get).thenReturn(5)
        }
        _ = MockStaticFactory.name
        _ = MockStaticMembersClass.version

        reset(MockStaticFactory.self, MockStaticMembersClass.self)

        verify(MockStaticFactory.self, never()).name.get()
        verify(MockStaticMembersClass.self, never()).version.get()
        #expect(TestUtils.catchCuckooFail { _ = MockStaticMembersClass.version } != nil)
    }

    @Test
    func clearingAndCheckingSeveralStaticMockTypes() {
        stub(MockStaticFactory.self) { stub in
            when(stub.name.get).thenReturn("a")
        }
        stub(MockStaticMembersClass.self) { stub in
            when(stub.version.get).thenReturn(5)
        }

        // Each check gets a call on one type only, first the second and then the first.
        _ = MockStaticMembersClass.version
        #expect(TestUtils.catchCuckooFail { verifyNoMoreInteractions(MockStaticFactory.self, MockStaticMembersClass.self) } != nil)
        clearInvocations(MockStaticFactory.self, MockStaticMembersClass.self)
        _ = MockStaticFactory.name
        #expect(TestUtils.catchCuckooFail { verifyNoMoreInteractions(MockStaticFactory.self, MockStaticMembersClass.self) } != nil)
        clearInvocations(MockStaticFactory.self, MockStaticMembersClass.self)
        verifyNoMoreInteractions(MockStaticFactory.self)
        verifyNoMoreInteractions(MockStaticMembersClass.self)

        clearStubs(MockStaticFactory.self, MockStaticMembersClass.self)
        #expect(TestUtils.catchCuckooFail { _ = MockStaticFactory.name } != nil)
        #expect(TestUtils.catchCuckooFail { _ = MockStaticMembersClass.version } != nil)
    }

    /// Cases run in parallel; each sees only its own stubs and calls.
    @Test(arguments: 0..<20)
    func parallelTestsDontShareStaticStubs(value: Int) async {
        stub(MockStaticFactory.self) { stub in
            when(stub.count.get).thenReturn(value)
        }
        await Task.yield()

        #expect(MockStaticFactory.count == value)
        verify(MockStaticFactory.self).count.get()
    }

    @Test
    func childTasksSeeTheTestsStubs() async {
        stub(MockStaticFactory.self) { stub in
            when(stub.count.get).thenReturn(9)
        }

        let value = await Task { MockStaticFactory.count }.value

        #expect(value == 9)
    }

    @Test
    func withStaticStubsStartsAFreshScope() async {
        stub(MockStaticFactory.self) { stub in
            when(stub.count.get).thenReturn(1)
        }

        withStaticStubs {
            stub(MockStaticFactory.self) { stub in
                when(stub.count.get).thenReturn(2)
            }
            #expect(MockStaticFactory.count == 2)
        }
        await withStaticStubs {
            stub(MockStaticFactory.self) { stub in
                when(stub.count.get).thenReturn(3)
            }
            await Task.yield()
            #expect(MockStaticFactory.count == 3)
            verify(MockStaticFactory.self).count.get()
        }

        #expect(MockStaticFactory.count == 1)
        verify(MockStaticFactory.self).count.get()
    }

    @Test
    func usingStaticMembersOutsideAScopeFails() {
        let failures = Locked<[String]>([])
        CuckooConfiguration.$current.withValue(CuckooConfiguration(defaultValues: .zeros, failureHandler: { failure in failures.withLock { $0.append(failure.message) } })) {
            StaticStubs.$current.withValue(nil) {
                _ = MockStaticFactory.count
            }
        }

        #expect(failures.withLock { $0 }.contains { $0.contains("outside a static stubs scope") })
    }

    @Test
    func staticMembersRefuseADefaultImplementation() {
        let failures = Locked<[String]>([])
        CuckooConfiguration.$current.withValue(CuckooConfiguration(defaultValues: .zeros, failureHandler: { failure in failures.withLock { $0.append(failure.message) } })) {
            MockStaticFactory.cuckooStaticManager.enableDefaultImplementation()
        }
        stub(MockStaticFactory.self) { stub in
            when(stub.count.get).thenReturn(3)
        }

        #expect(MockStaticFactory.count == 3)
        // Still unstubbed, rather than forwarded to a default implementation that doesn't exist.
        CuckooConfiguration.$current.withValue(CuckooConfiguration(defaultValues: .zeros, failureHandler: { failure in failures.withLock { $0.append(failure.message) } })) {
            #expect(MockStaticFactory.name == "")
        }
        let reported = failures.withLock { $0 }
        #expect(reported.count == 2)
        #expect(reported.first == "Static members have no default implementation. Stub them instead.")
        #expect(reported.last?.hasPrefix("No stub for the getter of name.") == true)
    }
}

