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
        if args.contains("--engine-upgrade-test") {
            // Like --install-test: the engine home stays `hermes` (not the self-test one), so the move is the real one.
            // CI only, from a test copy, into ONE_SUPPORT_DIR (fresh-install.yml installs an older pin there first).
            let env = ProcessInfo.processInfo.environment
            guard env["ONE_SUPPORT_DIR"] != nil, !TestWorld.isProduction(Env.support), env["GITHUB_ACTIONS"] == "true",
                Bundle.main.bundleIdentifier != TestWorld.productionID
            else {
                print("refusing: --engine-upgrade-test runs in CI only, from a test copy, with ONE_SUPPORT_DIR set to a scratch folder")
                exit(2)
            }
            Entry.runHeadless { exit(await EngineUpgradeCheck.run()) }
        }
    }
}
