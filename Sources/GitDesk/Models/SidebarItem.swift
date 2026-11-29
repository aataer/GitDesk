enum SidebarItem: Hashable {
    case changes
    case history
    case pullRequests
    /// Full ref name, e.g. `refs/heads/main`.
    case branch(String)
    /// Stash commit SHA.
    case stash(String)
    /// Tag name.
    case tag(String)
}
