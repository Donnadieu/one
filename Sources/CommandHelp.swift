import Foundation

/// `One --help`: the commands, printed, and One ends. Before Jan 1 2027 `--help` wasn't a command, so it opened a whole
/// second One (its engine, its helpers, the phone chat's replies) that a helper's command line then cut off.
enum CommandHelp {
    static func text() -> String {
        """
        One: your assistant. Opened with no words it's the app; these run and end:
          --search "words" [--room <name>]   find something in the brain
          --update [--from <One.app>] [--restart]   install the newest release (or a build), or only restart
          --browser-check | --browser-report   the hidden browser and its sign-ins
          --connect-chrome | --chrome-check   copy Chrome's sign-ins into the hidden browser, or check them
          --restore --list <path> | --restore <path> --from <copy>   earlier versions of a note
          --snapshot "<why>"   an instant copy of the brain now
          --grant-folder <path> <reason>   a folder they said yes to
          --limit-answer switch|wait|keep <job>   their answer to an account limit
          --github-backup status|verify   the rooms' GitHub copies
          --keeper   what macOS runs each minute: opens One again if it ended
          --help   this
        """
    }
    /// 0 after printing for `--help` / `-h`; nil for anything else.
    static func cli(_ args: [String]) -> Int32? {
        guard args.dropFirst().contains(where: { $0 == "--help" || $0 == "-h" }) else { return nil }
        print(text())
        return 0
    }
}
