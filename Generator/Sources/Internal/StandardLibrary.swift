/// Names that need no import: the Swift standard library, `_Concurrency` and `_StringProcessing`, which every file
/// imports implicitly, and their public top-level types, the type keywords, and the built-in attributes.
/// Generated code that names only these and the types of known modules uses no other module in its public
/// declarations.
///
/// The types are what `scripts/standard-library-names.sh` prints with each supported toolchain (Swift 6.3 and 6.4):
/// run it again when a Swift version is added. The keywords and attributes are kept by hand. A name these lack only
/// keeps an import public, which then warns as unused.
enum StandardLibrary {
    static let names: Set<String> = types.union(modules).union(keywords).union(attributes)

    /// The modules themselves, which qualified names such as the generated `any Swift.Error` name.
    private static let modules: Set<String> = ["Swift", "_Concurrency", "_StringProcessing"]

    private static let keywords: Set<String> = ["Any", "Self"]

    /// Built-in attributes that mocks may carry. Any other attribute's name counts as a declaration's, as a global
    /// actor's, a property wrapper's, a result builder's or a macro's is.
    private static let attributes: Set<String> = [
        "autoclosure", "available", "backDeployed", "concurrent", "convention", "diagnose", "discardableResult",
        "dynamicCallable", "dynamicMemberLookup", "escaping", "frozen", "globalActor", "inlinable", "isolated",
        "lifetime", "main", "nonobjc", "objc", "objcMembers", "preconcurrency", "propertyWrapper", "resultBuilder",
        "retroactive", "safe", "testable", "unchecked", "unknown", "unsafe", "usableFromInline", "warn_unqualified_access",
        "_alwaysEmitIntoClient", "_disfavoredOverload", "_implements", "_lifetime", "_spi", "_transparent",
    ]

    private static let types: Set<String> = [
        "Actor", "AdditiveArithmetic", "AnyActor", "AnyBidirectionalCollection", "AnyClass", "AnyCollection",
        "AnyHashable", "AnyIndex", "AnyIterator", "AnyKeyPath", "AnyObject", "AnyRandomAccessCollection",
        "AnyRegexOutput", "AnySequence", "Array", "ArraySlice", "AsyncCompactMapSequence", "AsyncDropFirstSequence",
        "AsyncDropWhileSequence", "AsyncFilterSequence", "AsyncFlatMapSequence", "AsyncIteratorProtocol",
        "AsyncMapSequence", "AsyncPrefixSequence", "AsyncPrefixWhileSequence", "AsyncSequence", "AsyncStream",
        "AsyncThrowingCompactMapSequence", "AsyncThrowingDropWhileSequence", "AsyncThrowingFilterSequence",
        "AsyncThrowingFlatMapSequence", "AsyncThrowingMapSequence", "AsyncThrowingPrefixWhileSequence",
        "AsyncThrowingStream", "BidirectionalCollection", "BinaryFloatingPoint", "BinaryInteger", "BitwiseCopyable",
        "Bool", "BooleanLiteralType", "BorrowingIteratorAdapter", "BorrowingIteratorProtocol", "ByteOrder", "CBool",
        "CChar", "CChar16", "CChar32", "CChar8", "CDouble", "CFloat", "CFloat16", "CInt", "CLong", "CLongDouble",
        "CLongLong", "CShort", "CSignedChar", "CUnsignedChar", "CUnsignedInt", "CUnsignedLong", "CUnsignedLongLong",
        "CUnsignedShort", "CVaListPointer", "CVarArg", "CWideChar", "CancellationError", "CaseIterable", "Character",
        "CheckedContinuation", "Clock", "ClosedRange", "Codable", "CodingKey", "CodingKeyRepresentable",
        "CodingUserInfoKey", "Collection", "CollectionDifference", "CollectionOfOne", "CommandLine", "Comparable",
        "ConcurrentValue", "ContiguousArray", "Continuation", "ContinuousClock", "ConvertibleFromBytes",
        "ConvertibleToBytes", "Copyable", "CountableClosedRange", "CountablePartialRangeFrom", "CountableRange",
        "CustomConsumingRegexComponent", "CustomDebugStringConvertible", "CustomLeafReflectable",
        "CustomPlaygroundDisplayConvertible", "CustomReflectable", "CustomStringConvertible", "DSLTree", "Decodable",
        "Decoder", "DecodingError", "DefaultIndices", "DefaultStringInterpolation", "Dictionary", "DictionaryIndex",
        "DictionaryIterator", "DictionaryLiteral", "DiscardingTaskGroup", "DiscontiguousSlice", "Double",
        "DropFirstSequence", "DropWhileSequence", "Duration", "DurationProtocol", "EmptyCollection", "Encodable",
        "Encoder", "EncodingError", "EnumeratedIterator", "EnumeratedSequence", "Equatable", "Error", "Escapable",
        "Executor", "ExecutorFactory", "ExecutorJob", "ExpressibleByArrayLiteral", "ExpressibleByBooleanLiteral",
        "ExpressibleByDictionaryLiteral", "ExpressibleByExtendedGraphemeClusterLiteral", "ExpressibleByFloatLiteral",
        "ExpressibleByIntegerLiteral", "ExpressibleByNilLiteral", "ExpressibleByStringInterpolation",
        "ExpressibleByStringLiteral", "ExpressibleByUnicodeScalarLiteral", "ExtendedGraphemeClusterType",
        "FixedWidthInteger", "FlattenCollection", "FlattenSequence", "Float", "Float16", "Float32", "Float64",
        "Float80", "FloatLiteralType", "FloatingPoint", "FloatingPointClassification", "FloatingPointRoundingRule",
        "FloatingPointSign", "FullyInhabited", "GlobalActor", "Hashable", "Hasher", "Identifiable",
        "IndexingIterator", "InlineArray", "InstantProtocol", "Int", "Int128", "Int16", "Int32", "Int64", "Int8",
        "IntegerLiteralType", "Iterable", "IteratorProtocol", "IteratorSequence", "Job", "JobPriority",
        "JoinedSequence", "KeyPath", "KeyValuePairs", "KeyedDecodingContainer", "KeyedDecodingContainerProtocol",
        "KeyedEncodingContainer", "KeyedEncodingContainerProtocol", "LazyCollection", "LazyCollectionProtocol",
        "LazyDropWhileCollection", "LazyDropWhileSequence", "LazyFilterCollection", "LazyFilterSequence",
        "LazyMapCollection", "LazyMapSequence", "LazyPrefixWhileCollection", "LazyPrefixWhileSequence",
        "LazySequence", "LazySequenceProtocol", "LosslessStringConvertible", "MainActor", "MainExecutor",
        "ManagedBuffer", "ManagedBufferPointer", "MemoryLayout", "Mirror", "MirrorPath", "MutableCollection",
        "MutableRawSpan", "MutableRef", "MutableSpan", "Never", "Numeric", "ObjectIdentifier", "OpaquePointer",
        "OptionSet", "Optional", "OutputRawSpan", "OutputSpan", "PartialAsyncTask", "PartialKeyPath",
        "PartialRangeFrom", "PartialRangeThrough", "PartialRangeUpTo", "PlatformExecutorFactory",
        "PlaygroundQuickLook", "PrefixSequence", "RandomAccessCollection", "RandomNumberGenerator", "Range",
        "RangeExpression", "RangeReplaceableCollection", "RangeSet", "RawRepresentable", "RawSpan", "Ref",
        "ReferenceID", "ReferenceWritableKeyPath", "Regex", "RegexComponent", "RegexRepetitionBehavior",
        "RegexSemanticLevel", "RegexWordBoundaryKind", "Repeated", "Result", "ReversedCollection", "RunLoopExecutor",
        "SIMD", "SIMD16", "SIMD2", "SIMD3", "SIMD32", "SIMD4", "SIMD64", "SIMD8", "SIMDMask", "SIMDScalar",
        "SIMDStorage", "SchedulingExecutor", "Sendable", "SendableMetatype", "Sequence", "SerialExecutor", "Set",
        "SetAlgebra", "SetIndex", "SetIterator", "SignedInteger", "SignedNumeric", "SingleValueDecodingContainer",
        "SingleValueEncodingContainer", "Slice", "Span", "StaticBigInt", "StaticString", "StrideThrough",
        "StrideThroughIterator", "StrideTo", "StrideToIterator", "Strideable", "String",
        "StringInterpolationProtocol", "StringLiteralType", "StringProtocol", "Substring", "SuspendingClock",
        "SystemRandomNumberGenerator", "Task", "TaskExecutor", "TaskGroup", "TaskLocal", "TaskPriority",
        "TextOutputStream", "TextOutputStreamable", "ThrowingDiscardingTaskGroup", "ThrowingTaskGroup", "UInt",
        "UInt128", "UInt16", "UInt32", "UInt64", "UInt8", "UTF16", "UTF32", "UTF8", "UTF8Span", "UnboundedRange",
        "UnboundedRange_", "UnfoldFirstSequence", "UnfoldSequence", "Unicode", "UnicodeCodec",
        "UnicodeDecodingResult", "UnicodeScalar", "UnicodeScalarType", "UnimplementedMainExecutor",
        "UnimplementedTaskExecutor", "UniqueArray", "UniqueBox", "UnkeyedDecodingContainer",
        "UnkeyedEncodingContainer", "Unmanaged", "UnownedJob", "UnownedSerialExecutor", "UnownedTaskExecutor",
        "UnsafeBufferPointer", "UnsafeConcurrentValue", "UnsafeContinuation", "UnsafeCurrentTask",
        "UnsafeMutableBufferPointer", "UnsafeMutablePointer", "UnsafeMutableRawBufferPointer",
        "UnsafeMutableRawPointer", "UnsafePointer", "UnsafeRawBufferPointer", "UnsafeRawPointer", "UnsafeSendable",
        "UnsafeThrowingContinuation", "UnsignedInteger", "Void", "WritableKeyPath", "Zip2Sequence",
    ]
}
