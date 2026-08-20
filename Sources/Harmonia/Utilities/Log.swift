import Foundation
import os

/// Journalisation centralisée, basée sur `os.Logger` (unifié avec Console.app).
///
/// Chaque sous-système possède son propre logger afin de pouvoir filtrer
/// finement dans Console.app : `subsystem:com.harmonia.app category:audio`.
enum Log {
    private static let subsystem = "com.harmonia.app"

    static let audio     = Logger(subsystem: subsystem, category: "audio")
    static let library   = Logger(subsystem: subsystem, category: "library")
    static let metadata  = Logger(subsystem: subsystem, category: "metadata")
    static let store     = Logger(subsystem: subsystem, category: "store")
    static let network   = Logger(subsystem: subsystem, category: "network")
    static let ui        = Logger(subsystem: subsystem, category: "ui")
    static let general   = Logger(subsystem: subsystem, category: "general")
}
