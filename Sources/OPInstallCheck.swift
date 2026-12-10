import Foundation

// MARK: - Part of `One --test-browser`: 1Password's command-line tool downloads, checks out and installs (bug #267)

/// EK's Mac (macOS 15.6.1), Dec 2026: Connections › Passwords › 1Password › Install it always said "The download didn't
/// check out as 1Password's own tool". It failed on every Mac, not just EK's: `spctl -a -t install` prints nothing
/// when it accepts (only `-v` prints "accepted"), and One looked for the word. Probed on GitHub's macOS 15.7 Intel,
/// 15.8 Apple, 26.6 Intel and 26.7 Apple runners (Dec 9 2026): every one answered the same, so the replays below are
/// what those Macs printed. One also always fetched the Apple-chip build, which an Intel Mac can't run
/// ("Bad CPU type in executable").
enum OPInstallCheck {
    /// What a Mac prints for each check on 1Password's real `op` (the probe's transcript), with one answer changed.
    static func replay(spctl: (Int32, String)? = nil, requirement: Int32 = 0, team: String = "2BUA8C4S2C", op: (Int32, String) = (0, "2.43.0\n"))
        -> (String, [String]) -> (Int32, String)
    {
        { exe, args in
            switch exe {
            case "/usr/bin/codesign" where args.contains("-dv"):
                return (
                    0,
                    "Identifier=com.1password.op\nFormat=Mach-O thin (arm64)\nCodeDirectory v=20500 flags=0x10000(runtime)\nTeamIdentifier=\(team)\n"
                )
            case "/usr/bin/codesign" where args.contains("-R"):
                return requirement == 0 ? (0, "") : (requirement, "\(args.last ?? ""): does not satisfy its designated Requirement\n")
            case "/usr/bin/codesign": return (0, "")
            case "/usr/sbin/spctl":
                if let s = spctl { return s }
                return args.contains("-v") ? (0, "\(args.last ?? ""): accepted\nsource=Notarized Developer ID\n") : (0, "")
            default: return op
            }
        }
    }

    static func run(_ expect: (Bool, String) -> Void) {
        let real = OPInstall.run
        defer { OPInstall.run = real }
        let path = "/tmp/op-download/op"

        // Cause 1: macOS says "accepted" only with -v. Every Mac (15 and 26, Apple and Intel) printed nothing here.
        OPInstall.run = replay()
        let ok = OPInstall.verify(path)
        expect(ok == nil, "1Password's real op checks out where spctl accepts silently (macOS 15 and 26): \(ok?.check.rawValue ?? "passed")")

        // Each check that fails names itself, so a report says which one.
        OPInstall.run = replay(spctl: (3, "\(path): rejected\nsource=Unnotarized Developer ID\n"))
        expect(OPInstall.verify(path)?.check == .notarization, "Gatekeeper rejects it: the notarization check fails, by name")
        OPInstall.run = replay(requirement: 3)
        expect(OPInstall.verify(path)?.check == .team, "not signed by 1Password's team as Apple issued it: the team check fails, by name")
        OPInstall.run = replay(team: "ABCDE12345")
        expect(OPInstall.verify(path)?.check == .team, "another developer's team id: the team check fails, by name")
        OPInstall.run = replay(op: (-1, ""))
        expect(OPInstall.verify(path)?.check == .runs, "the wrong chip's build (Bad CPU type): the runs check fails, by name")
        OPInstall.run = real
        let fake = Env.support.appendingPathComponent("fake-op-267")
        try? "#!/bin/sh\necho 2.43.0\n".write(to: fake, atomically: true, encoding: .utf8)
        _ = OPInstall.sh("/bin/chmod", ["755", fake.path])
        expect(OPInstall.verify(fake.path)?.check == .signature, "an unsigned look-alike fails the signature check first")

        // Cause 2: the build that matches the Mac's chip.
        expect(
            OPInstall.zipURL("2.43.0", chip: "amd64")?.absoluteString
                == "https://cache.agilebits.com/dist/1P/op2/pkg/v2.43.0/op_darwin_amd64_v2.43.0.zip",
            "an Intel Mac gets 1Password's Intel build")
        let arm = OPInstall.sh("/usr/sbin/sysctl", ["-n", "hw.optional.arm64"]).1.hasPrefix("1")
        expect(OPInstall.chip == (arm ? "arm64" : "amd64"), "the build is picked from this Mac's own chip (\(OPInstall.chip))")

        // A failed check: a plain way forward, and the check's name in the log the bug report reads.
        let n = OPInstall.failed(.notarization, "rejected")
        expect(
            n.contains("Apple") && n.contains("1password.com/downloads/command-line") && n.contains("Nothing was installed"),
            "notarization failed: says Apple couldn't confirm it, and where to get 1Password's own installer")
        let r = OPInstall.failed(.runs, "")
        expect(r.contains("wouldn't run on this Mac") && r != n, "the runs check has its own plain words")
        let logged = BugFacts.errors(BugFacts.errorLog())
        expect(
            logged.contains { $0.contains("1Password's command-line tool failed its notarization check") },
            "the failed check is named in the error log the bug button sends")

        // For real: 1Password's own download, every check, installed into One's folder (a scratch one here).
        let done = Box<String??>(nil)
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            done.v = .some(await OPInstall.install())
            sem.signal()
        }
        sem.wait()
        let said = (done.v ?? nil) ?? nil
        expect(said == nil, "1Password's real download installs on this Mac: \(said ?? "installed")")
        let op = OPInstall.dir.appendingPathComponent("op").path
        let v = OPInstall.sh(op, ["--version"])
        expect(v.0 == 0 && v.1.first?.isNumber == true, "the installed op runs: \(v.1.trimmingCharacters(in: .whitespacesAndNewlines))")
        try? FileManager.default.removeItem(at: OPInstall.dir)
    }
}
