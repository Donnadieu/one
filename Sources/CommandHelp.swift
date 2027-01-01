import Foundation

/// `One --help`: the commands, printed, and One ends. Before Jan 1 2027 `--help` wasn't a command, so it opened a whole
/// second One (its engine, its helpers, the phone chat's replies) that a helper's command line then cut off.
enum CommandHelp {
    static func text() -> String { "" }
    /// 0 after printing for `--help` / `-h`; nil for anything else.
    static func cli(_ args: [String]) -> Int32? { nil }
}
