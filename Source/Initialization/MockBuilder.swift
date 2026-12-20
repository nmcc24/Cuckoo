/// Configures a class mock while ``createMock(_:configuration:)`` creates it.
public final class MockBuilder {
    private let manager: MockManager

    init(manager: MockManager) {
        self.manager = manager
    }

    /// Makes the new mock call its superclass's real implementation for every unstubbed member.
    public func enableSuperclassSpy() {
        manager.enableSuperclassSpy()
    }

    /// Makes the new mock return the default value the test injected for every unstubbed member's type, without
    /// recording a failure, as ``Mock/enableDefaultValues()`` does.
    public func enableDefaultValues() {
        manager.enableDefaultValues()
    }
}
