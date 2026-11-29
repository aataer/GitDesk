import Testing
@testable import GitDesk

struct AskPassTests {
    @Test(arguments: [
        ("Password for 'https://ada@github.com': ", AskPass.Kind.secret),
        ("Enter passphrase for key '/Users/ada/.ssh/id_ed25519': ", .secret),
        ("Username for 'https://github.com': ", .text),
        ("Are you sure you want to continue connecting (yes/no/[fingerprint])? ", .confirmation),
    ] as [(String, AskPass.Kind)])
    func classifiesPrompts(prompt: String, kind: AskPass.Kind) {
        #expect(AskPass.kind(of: prompt) == kind)
    }
}
