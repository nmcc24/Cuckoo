/// The public top-level types of Foundation's modules, which a mock may name where its source imports one of them:
/// such a name is that module's, so another SDK module that the source imports publicly isn't needed for it.
///
/// The types are what `scripts/standard-library-names.sh FoundationEssentials`, `… FoundationInternationalization`
/// and `… Foundation` print with each supported toolchain (Swift 6.3 and 6.4) on Linux, where swift-foundation and
/// swift-corelibs-foundation declare the types that Apple's Foundation declares or re-exports from its Objective-C
/// modules. Run them again when a Swift version is added. A name these lack only keeps an import public, which then
/// warns as unused.
enum FoundationNames {
    /// Each module's names, with those of the modules it re-exports: Foundation re-exports the other two.
    static let byModule: [String: Set<String>] = [
        "FoundationEssentials": essentials,
        "FoundationInternationalization": internationalization,
        "Foundation": essentials.union(internationalization).union(foundation),
    ]

    private static let essentials: Set<String> = [
        "AttributeContainer", "AttributeDynamicLookup", "AttributeScope", "AttributeScopeCodableConfiguration",
        "AttributeScopes", "AttributedString", "AttributedStringAttributeMutation", "AttributedStringKey",
        "AttributedStringProtocol", "AttributedSubstring", "Calendar", "CocoaError", "CodableAttributedStringKey",
        "CodableConfiguration", "CodableWithConfiguration", "ComparableComparator", "ComparisonResult",
        "ContiguousBytes", "Data", "DataProtocol", "Date", "DateComponents", "DateInterval", "Decimal",
        "DecodableAttributedStringKey", "DecodableWithConfiguration", "DecodingConfigurationProviding",
        "DiscontiguousAttributedSubstring", "DiscreteFormatStyle", "EncodableAttributedStringKey",
        "EncodableWithConfiguration", "EncodingConfigurationProviding", "Expression", "FileAttributeKey",
        "FileAttributeType", "FileManager", "FileManagerDelegate", "FileProtectionType", "FormatStyle", "IndexPath",
        "JSONDecoder", "JSONEncoder", "Locale", "LocalizedError", "MarkdownDecodableAttributedStringKey",
        "MutableDataProtocol", "NotificationCenter", "OperatingSystemVersion", "POSIXError", "ParseStrategy",
        "ParseableFormatStyle", "Predicate", "PredicateBindings", "PredicateError", "PredicateExpression",
        "PredicateExpressions", "ProcessInfo", "ProgressManager", "ProgressReporter", "PropertyListDecoder",
        "PropertyListEncoder", "ScopedAttributeContainer", "SortComparator", "SortOrder", "StandardPredicateExpression",
        "Subprogress", "TimeInterval", "TimeZone", "URL", "URLComponents", "URLQueryItem", "URLResourceKey", "UUID",
    ]

    private static let internationalization: Set<String> = [
        "ByteCountFormatStyle", "CurrencyFormatStyleConfiguration", "DescriptiveNumberFormatConfiguration", "Dimension",
        "FloatingPointFormatStyle", "FloatingPointParseStrategy", "FormatStyleCapitalizationContext",
        "IntegerFormatStyle", "IntegerParseStrategy", "KeyPathComparator", "ListFormatStyle", "Measurement",
        "NumberFormatStyleConfiguration", "SortDescriptor", "StringStyle", "UnitDuration",
    ]

    private static let foundation: Set<String> = [
        "AffineTransform", "AlignmentOptions", "BlockOperation", "Bundle", "ByteCountFormatter", "CGFloat", "CGPoint",
        "CGRect", "CGRectEdge", "CGSize", "CharacterSet", "Comparator", "CustomNSError", "DateFormatter",
        "DateIntervalFormatter", "Dimension", "EnergyFormatter", "FileHandle", "Formatter", "Host",
        "ISO8601DateFormatter", "IndexSet", "InflectionRule", "InputStream", "JSONSerialization", "LengthFormatter",
        "MassFormatter", "Measurement", "Morphology", "NSAffineTransform", "NSAffineTransformStruct", "NSArray",
        "NSAttributedString", "NSBinarySearchingOptions", "NSCache", "NSCacheDelegate", "NSCalendar", "NSCharacterSet",
        "NSCoder", "NSCoding", "NSComparisonPredicate", "NSCompoundPredicate", "NSCondition", "NSConditionLock",
        "NSCopying", "NSCountedSet", "NSData", "NSDate", "NSDateComponents", "NSDateInterval", "NSDecimalNumber",
        "NSDecimalNumberBehaviors", "NSDecimalNumberHandler", "NSDictionary", "NSEdgeInsets", "NSEnumerationOptions",
        "NSEnumerator", "NSError", "NSErrorDomain", "NSExceptionName", "NSExpression", "NSIndexPath", "NSIndexSet",
        "NSIndexSetIterator", "NSKeyedArchiver", "NSKeyedArchiverDelegate", "NSKeyedUnarchiver",
        "NSKeyedUnarchiverDelegate", "NSLocale", "NSLock", "NSLocking", "NSMeasurement", "NSMutableArray",
        "NSMutableAttributedString", "NSMutableCharacterSet", "NSMutableCopying", "NSMutableData",
        "NSMutableDictionary", "NSMutableIndexSet", "NSMutableOrderedSet", "NSMutableSet", "NSMutableString",
        "NSNotification", "NSNull", "NSNumber", "NSObject", "NSObjectProtocol", "NSOrderedSet", "NSOrthography",
        "NSPersonNameComponents", "NSPoint", "NSPointArray", "NSPointPointer", "NSPredicate", "NSRange",
        "NSRangePointer", "NSRect", "NSRectArray", "NSRectEdge", "NSRectPointer", "NSRecursiveLock",
        "NSRegularExpression", "NSSecureCoding", "NSSet", "NSSize", "NSSizeArray", "NSSizePointer", "NSSortDescriptor",
        "NSSortOptions", "NSString", "NSTextCheckingKey", "NSTextCheckingResult", "NSTimeZone", "NSURL",
        "NSURLComponents", "NSURLQueryItem", "NSUUID", "NSValue", "NSZone", "Notification", "NotificationQueue",
        "NumberFormatter", "ObjCBool", "Operation", "OperationQueue", "OutputStream", "PersonNameComponents",
        "PersonNameComponentsFormatter", "Pipe", "Port", "PortDelegate", "PortMessage", "Process", "Progress",
        "ProgressKind", "ProgressReporting", "ProgressUserInfoKey", "PropertyListSerialization", "QualityOfService",
        "RecoverableError", "ReferenceConvertible", "RunLoop", "Scanner", "SocketNativeHandle", "SocketPort", "Stream",
        "StreamDelegate", "StreamNetworkServiceTypeValue", "StreamSOCKSProxyConfiguration", "StreamSOCKSProxyVersion",
        "StreamSocketSecurityLevel", "StringTransform", "Thread", "TimeInterval", "Timer", "URLError",
        "URLFileResourceType", "URLResourceKey", "URLResourceValues", "Unit", "UnitAcceleration", "UnitAngle",
        "UnitArea", "UnitConcentrationMass", "UnitConverter", "UnitConverterLinear", "UnitDispersion", "UnitDuration",
        "UnitElectricCharge", "UnitElectricCurrent", "UnitElectricPotentialDifference", "UnitElectricResistance",
        "UnitEnergy", "UnitFrequency", "UnitFuelEfficiency", "UnitIlluminance", "UnitInformationStorage", "UnitLength",
        "UnitMass", "UnitPower", "UnitPressure", "UnitSpeed", "UnitTemperature", "UnitVolume", "UserDefaults",
    ]
}
