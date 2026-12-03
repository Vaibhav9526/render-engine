// The standalone build has no analytics or automatic update SDKs.
enum ClickyTelemetry {
    static func capture(_ event: String, properties: [String: Any] = [:]) {}
}

enum ClickyUpdater {
    static func start() {}
}
