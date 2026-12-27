import Foundation

// Red-first stand-in: the checks in ActivityGroundCheck.swift, before the fix.
extension Activity {
    static func unconfirmed(
        _ did: [(what: String, place: String, link: String?)], helper: String, sid: String?, since: Date, seen: [Line], ledger: [[String: Any]],
        able: Set<String> = [], exists: (String) -> Bool = { _ in true }
    ) -> [String?] { did.map { _ in nil } }
    static func able(_ sid: String?, since: Date, file: URL) -> Set<String> { [] }
    static func cardNote(_ whats: [String]) -> String { "" }
}
