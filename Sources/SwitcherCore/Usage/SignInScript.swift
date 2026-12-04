import Foundation

/// The script "Sign In in Terminal" hands to Terminal: the tool's own sign-in command, run where
/// the user can see it. It is all the app does about a sign-in — it reads nothing the command
/// prints and touches no credential; the tool stores its own sign-in as it always does.
public enum SignInScript {
    /// The PATH the command runs with, around Terminal's own (`UsageSignInRemedy.searchPath`).
    public struct SearchPath: Equatable, Sendable {
        /// In front of Terminal's PATH: the found CLI's own folders, so an interpreter installed
        /// with it is the one it starts with.
        public let front: String
        /// After Terminal's PATH: the PATH a usage read gives the CLI, for an interpreter
        /// Terminal's has not.
        public let back: String
    }

    /// The script's text. It removes itself as it starts, so nothing runnable stays in the store;
    /// says what it runs; and runs it. `command` is used as it is: the tool's fixed command
    /// (`UsageText.cliCommand`), or a Claude profile's with its path already quoted
    /// (`ClaudeProfileSignInHint`). `searchPath`, when there is one, goes around Terminal's PATH
    /// for that command: its front before it, its back after it.
    public static func text(command: String, searchPath: SearchPath? = nil) -> String {
        let path = searchPath.map {
            let front = ClaudeProfileSignInHint.shellQuoted($0.front), back = ClaudeProfileSignInHint.shellQuoted($0.back)
            return "export PATH=\(front)${PATH:+:$PATH}:\(back)\n"
        } ?? ""
        return """
        #!/bin/zsh
        # Written by UsageSwitch when you chose to sign in in Terminal. It runs the tool's own
        # sign-in command and nothing else, and UsageSwitch reads nothing from it.
        rm -f -- "$0"
        print -r -- \(ClaudeProfileSignInHint.shellQuoted("UsageSwitch: " + command))
        \(path)\(command)

        """
    }

    /// Where a tool's script stands: one per tool, in a folder of its own in the store.
    public static func url(for provider: UsageProvider, env: SwitcherEnvironment) -> URL {
        env.storeDir.appendingPathComponent("run", isDirectory: true)
            .appendingPathComponent("sign-in-\(provider.rawValue).command")
    }

    /// Writes the script — through the store's own gate, runnable by the user alone — replacing an
    /// earlier one, and says where it is.
    public static func write(command: String, searchPath: SearchPath? = nil, provider: UsageProvider,
                             env: SwitcherEnvironment, fs: SafeFS) throws -> URL {
        let url = url(for: provider, env: env)
        try fs.createDirectory(url.deletingLastPathComponent())
        try fs.write(Data(text(command: command, searchPath: searchPath).utf8), to: url, permissions: 0o700)
        return url
    }

    /// Takes a tool's script away again: Terminal could not be opened on it, so it will not run
    /// and remove itself, and nothing runnable is to stay in the store.
    public static func discard(provider: UsageProvider, env: SwitcherEnvironment, fs: SafeFS) {
        // Nothing to say if it is already gone; the next click writes over one that would not go.
        try? fs.remove(url(for: provider, env: env))
    }
}
