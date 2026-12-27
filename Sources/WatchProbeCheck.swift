import Foundation

/// Part of the watch checks (HelperWatchCheck): which commands One may run itself for a watch (read-only only), what
/// counts as a change, and the CHECK line (WatchProbe.swift; the design review's gap 6).
enum WatchProbeCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let ok = [
            "gh pr checks 209 -R Donnadieu/one", "gh run list -R a/b --limit 3 | head -5",
            "curl -s https://example.com/price | grep -o 'Price: [0-9.]*'",
            "git ls-remote https://github.com/a/b refs/heads/main", "cat /tmp/x.txt", "gh api repos/a/b/pulls/9 --jq .state 2>/dev/null",
            "sed -n 1,5p /tmp/x",
        ]
        for c in ok { check("watch check: may run `\(c)`", WatchProbe.allowed(c)) }
        let no = [
            "gh pr merge 209", "gh pr comment 9 -b hi", "gh api -X POST repos/a/b/issues", "gh api repos/a/b/issues -f title=x",
            "curl -d x=1 https://a.b", "curl -X DELETE https://a.b", "curl -o /tmp/f https://a.b", "cat a; rm -rf ~",
            "cat a && gh pr merge 1", "echo hi > ~/x", "cat $(whoami)", "python3 post.py", "sed -i '' s/a/b/ f", "rm f", "git push",
            "osascript -e x", "cat `id`", "gh pr checks 1 | sh", "gh pr view 1 --web", "curl --data=x https://a.b",
        ]
        for c in no { check("watch check: refuses `\(c)`", !WatchProbe.allowed(c)) }
        check("watch check: CHECK line read", WatchProbe.from("First check: running.\nCHECK: `gh pr checks 9 -R a/b`") == "gh pr checks 9 -R a/b")
        check("watch check: no CHECK line, none", WatchProbe.from("First check: running.") == nil)
        check("watch check: CHECK line left out of what he reads", WatchProbe.strip("First.\nCHECK: cat x") == "First.")
        let a = "build\tpass\t2m3s\thttps://x\ncheck (part 1)\tpending\t0\nupdated 3 minutes ago at 10:42 PM"
        let b = "build\tpass\t2m51s\thttps://x\ncheck (part 1)\tpending\t0\nupdated 7 minutes ago at 10:46 PM"
        check("watch check: only elapsed and clock times changed is no change", WatchProbe.fingerprint(a) == WatchProbe.fingerprint(b))
        check(
            "watch check: a status changing is a change",
            WatchProbe.fingerprint(a) != WatchProbe.fingerprint(a.replacingOccurrences(of: "pending", with: "pass")))
        check("watch check: a price changing is a change", WatchProbe.fingerprint("Price: 412.00") != WatchProbe.fingerprint("Price: 389.00"))
        check("watch check: intervals", WatchProbe.seconds("10m") == 600 && WatchProbe.seconds("1h") == 3600 && WatchProbe.seconds("2s") == 5)
    }
}
