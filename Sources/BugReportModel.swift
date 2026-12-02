import SwiftUI

// MARK: - The bug button in the chat (not built yet: BugReportCheck.swift comes first)

extension Model {
    func bugLines(_ text: String) -> String { text }
    func keepBugReport() {}
    func sendBugReport() async {
        if let r = bug.approve() { _ = await BugReports.sender(Data(r.text.utf8)) }
    }
}
