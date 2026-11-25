import UniformTypeIdentifiers

extension UTType {
    /// The TDMS file type, declared in Resources/TDMSee-Info.plist as an imported type.
    ///
    /// Looked up by extension first so that if National Instruments software on the
    /// device declares its own identifier for .tdms files, that one wins and the file
    /// picker still matches. Falls back to `.data` only if no declaration is found,
    /// which should not happen with the Info.plist entry in place.
    static let tdms: UTType = {
        if let type = UTType(filenameExtension: "tdms", conformingTo: .data) {
            return type
        }
        return UTType(importedAs: "com.ni.tdms", conformingTo: .data)
    }()
}
