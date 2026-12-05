import Foundation

// MARK: - Engine command lines (moved out of App.swift's `main()` so it stays under 600 lines)
// `--test-skills` (a scratch Hermes home), `--apply-overlay`, `--engine-upgrade-test` (CI only, from a test copy).

enum EngineCLI {
    static func main(_ args: [String]) {
        if args.contains("--test-skills") {
            TestWorld.enter()  // scratch Hermes home; run with ONE_SUPPORT_DIR set to an empty folder
            guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
                print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
                exit(2)
            }
            exit(BundledSkills.check())
        }
        if args.contains("--apply-overlay") {
            print(Installer.applyOverlay() ? "overlay ok" : "overlay failed")
            print(Installer.hooksReport())  // human step + standing goals
            exit(0)
        }
        if args.contains("--engine-upgrade-test") { EngineUpgradeCheck.fromCommandLine() }  // CI only (EngineUpgradeCheck.swift)
    }
}
