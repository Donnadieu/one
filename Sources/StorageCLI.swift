import Foundation

// MARK: - Brain storage commands, in one place

/// Every command-line mode of the storage plan (Made by Iris, "2026-11-04 Storage design for One.md"), so App.swift's
/// `main()` needs one line for all of them. Each `cli` returns nil when the arguments aren't its own.
enum StorageCLI {
    static func run(_ args: [String]) -> Int32? {
        FirstLaunchCheck.main(args)  // `--test-first-launch` (fresh-install workflow, CI only)
        RememberCheck.main(args)  // `--test-remember` (preflight part 5, CI only)
        if let c = RememberRun.cli(args) { return c }  // --remember list|save|skip|edit|try (RememberCLI.swift)
        _ = ListenerCheck.launch()  // `--test-listener` (preflight, CI only): App.swift is at its line limit
        if let c = FrontPage.cli(args) ?? SkillFiler.cli(args) { return c }  // --front-page, --file-skills
        if let c = History.cli(args) ?? Offsite.cli(args) ?? HistoryRender.cli(args) ?? HistoryCheck.cli(args) { return c }  // copies, restore
        if let c = GitHubBackup.cli(args) ?? GitHubBackupCheck.cli(args) { return c }  // --github-backup, --test-github-backup
        if let c = ImproveCLI.run(args) { return c }  // --improve: the score and the nightly review (Improve*.swift)
        if let c = HiddenBrowser.cli(args) { return c }  // --hidden-browser, --test-hidden-browser (HiddenBrowser.swift)
        if let c = Keeper.cli(args) { return c }  // --keeper: macOS runs it every minute; opens One again if it ended (Keeper.swift)
        if let c = HealthWatch.cli(args) ?? Limit.cli(args) { return c }  // --health, --limit-answer
        if TidyCheck.launch() { return 0 }  // --test-tidy (preflight, CI only)
        if let c = Tidy.cli(args) { return c }  // --tidy plan: what the garbage collector would clear (Tidy.swift)
        if let c = UpdateRequest.cli(args) { return c }  // --update [--from <One.app>] [--restart]: install/restart once nothing is at work
        if let c = ConnectionCheck.cli(args) { return c }
        if let c = SharedGuard.cli(args) { return c }  // --shared-guard open|hold <room>  // --check-connections, --install-op
        return nil
    }
}
