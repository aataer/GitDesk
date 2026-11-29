// Entry point. The same executable doubles as git's credential prompt (see AskPass), which must
// start fast and must not bring up the app, so it is checked before SwiftUI starts.
if AskPass.isRequested {
    AskPass.run()
} else {
    GitDeskApp.main()
}
