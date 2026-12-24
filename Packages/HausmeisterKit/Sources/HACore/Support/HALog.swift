import os

/// Central loggers, grouped by subsystem area so they can be filtered in Console.app.
public enum HALog {
    private static let subsystem = "Hausmeister"
    public static let auth = Logger(subsystem: subsystem, category: "auth")
    public static let rest = Logger(subsystem: subsystem, category: "rest")
    public static let websocket = Logger(subsystem: subsystem, category: "websocket")
    public static let entities = Logger(subsystem: subsystem, category: "entities")
    public static let dashboard = Logger(subsystem: subsystem, category: "dashboard")
}
