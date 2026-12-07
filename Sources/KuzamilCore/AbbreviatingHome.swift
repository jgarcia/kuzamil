/// `path` with the home folder `home` written as `~`, as Results and breadcrumbs show paths. Left as
/// it is when `home` is unknown or the path isn't inside it.
func abbreviatingHome(_ path: String, home: String?) -> String {
    guard let home, !home.isEmpty else { return path }
    if path == home { return "~" }
    if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
    return path
}
