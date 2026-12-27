import TVBarStorage

extension ClientKeyStore {
    static let shared = ClientKeyStore(
        fileURL: defaultFileURL,
        defaults: .standard,
        legacyFileURL: defaultLegacyFileURL,
        log: { DiagnosticsLog.log("keys", $0) }
    )
}
