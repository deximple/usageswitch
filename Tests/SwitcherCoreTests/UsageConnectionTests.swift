import Foundation
import Testing
@testable import SwitcherCore

@Suite("Connect-usage eligibility")
struct UsageConnectionTests {
    private func row(_ p: UsageProvider, _ state: UsageState) -> AccountUsage {
        AccountUsage(id: "\(p.rawValue):x", provider: p, accountRef: "x", label: "x",
                     plan: nil, windows: [], state: state, readAt: Date(), toolVersion: nil)
    }

    @Test("only consent-required providers in connectionRequired and ungranted are eligible")
    func eligible() {
        let enabled: Set<UsageProvider> = []
        for provider in UsageProvider.allCases where provider.requiresConsent {
            #expect(UsageCollection.canConnect(row(provider, .unavailable(.connectionRequired)),
                                               enabledProviders: enabled))
        }
    }

    @Test("only connections turned off and still off are hidden; unknown and consent-free values never hide")
    func hiddenConnections() {
        let settings = SwitcherSettings(cursorUsageEnabled: false, usageConnections: ["grok", "grok.v2"],
                                        turnedOffUsageConnections: ["grok", "devin", "cursor", "claude", "bogus"])
        #expect(settings.hiddenUsageProviders == [.devin, .cursor])
    }

    @Test("settings saved before this option hide nothing")
    func olderSettingsHideNothing() throws {
        let legacy = try JSONDecoder().decode(SwitcherSettings.self,
                                              from: Data(#"{"usageConnections":["grok"]}"#.utf8))
        #expect(legacy.turnedOffUsageConnections == nil)
        #expect(legacy.hiddenUsageProviders.isEmpty)
    }

    @Test("granted provider is not eligible")
    func granted() {
        let enabled: Set<UsageProvider> = [.grok]
        #expect(!UsageCollection.canConnect(row(.grok, .unavailable(.connectionRequired)),
                                            enabledProviders: enabled))
    }

    @Test("other states are never eligible")
    func otherStates() {
        let enabled: Set<UsageProvider> = []
        for state in [UsageState.ok, .notReporting,
                      .unavailable(.noSignIn), .unavailable(.cliMissing),
                      .unavailable(.schemaChanged), .failed(.network),
                      .failed(.connectionRequired)] {
            #expect(!UsageCollection.canConnect(row(.grok, state), enabledProviders: enabled))
        }
    }

    @Test("non-consent providers are never eligible even for connectionRequired")
    func nonConsent() {
        let enabled: Set<UsageProvider> = []
        #expect(!UsageCollection.canConnect(row(.claude, .unavailable(.connectionRequired)),
                                            enabledProviders: enabled))
        #expect(!UsageCollection.canConnect(row(.codex, .unavailable(.connectionRequired)),
                                            enabledProviders: enabled))
    }
}

/// Antigravity and Gemini were re-described in 2.1.5 (audit A-04): a grant given under the old
/// wording does not carry over.
@Suite("Usage connection disclosure versions")
struct UsageConnectionDisclosureTests {
    @Test func aGrantFromBeforeTheNewDisclosureIsNotEnough() {
        for (provider, marker) in [(UsageProvider.antigravity, "antigravity.v3"), (.gemini, "gemini.v2"), (.grok, "grok.v2"), (.opencode, "opencode.v2")] {
            let old = SwitcherSettings(usageConnections: [provider.rawValue])
            #expect(!old.enabledUsageProviders.contains(provider))
            let current = SwitcherSettings(usageConnections: [provider.rawValue, marker])
            #expect(current.enabledUsageProviders.contains(provider))
        }
        // Prior Antigravity v2 consent (before direct OAuth/API removal) does not carry over.
        #expect(SwitcherSettings(usageConnections: ["antigravity", "antigravity.v2"]).enabledUsageProviders.isEmpty)
        // The Gemini refresh entry is not the disclosure marker.
        #expect(SwitcherSettings(usageConnections: ["gemini", "gemini.tokenRefresh"]).enabledUsageProviders.isEmpty)
    }

    @Test func markersAloneNeverGrant() {
        #expect(SwitcherSettings(usageConnections: ["antigravity.v3", "gemini.v2", "grok.v2", "opencode.v2"]).enabledUsageProviders.isEmpty)
        #expect(SwitcherSettings(usageConnections: ["gemini.v2", "antigravity"]).enabledUsageProviders.isEmpty)
    }

    /// Cursor was re-described when its dialog began naming the `cursor-agent status` run. Its
    /// on/off flag stays the switch; the marker says the flag was set under the current wording.
    @Test func aCursorGrantFromBeforeTheNewDisclosureIsNotEnough() {
        let old = SwitcherSettings(cursorUsageEnabled: true)
        #expect(old.enabledUsageProviders.isEmpty)
        // Not hidden either: the row offers Connect usage again.
        #expect(old.hiddenUsageProviders.isEmpty)
        #expect(SwitcherSettings(cursorUsageEnabled: true, usageConnections: ["cursor"])
            .enabledUsageProviders.isEmpty)
        #expect(SwitcherSettings(cursorUsageEnabled: true, usageConnections: ["cursor.v2"])
            .enabledUsageProviders == [.cursor])
    }

    @Test func theCursorMarkerNeverTurnsCursorOn() {
        #expect(SwitcherSettings(usageConnections: ["cursor", "cursor.v2"]).enabledUsageProviders.isEmpty)
        #expect(SwitcherSettings(cursorUsageEnabled: false, usageConnections: ["cursor", "cursor.v2"])
            .enabledUsageProviders.isEmpty)
    }

    @Test func savingACursorGrantWritesItsMarker() {
        let saved = SwitcherSettings.usageConnectionsValue(providers: [.cursor, .grok], geminiTokenRefresh: false)
        #expect(saved == ["cursor", "cursor.v2", "grok", "grok.v2"])
        // What is saved is granted when read back, and turning Cursor off drops the marker with it.
        #expect(SwitcherSettings(cursorUsageEnabled: true, usageConnections: saved).enabledUsageProviders
            == [.cursor, .grok])
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.grok], geminiTokenRefresh: false) == ["grok", "grok.v2"])
    }

    /// `cursor-agent status` runs once for an expired token, not on each refresh.
    @Test func theCursorDisclosureDoesNotPromiseAStatusRunPerRefresh() {
        let perRefresh: [AppLanguage: String] = [
            .en: "once per refresh", .ko: "갱신할 때마다 `cursor-agent status`",
            .ja: "更新のたびに `cursor-agent status`", .es: "una vez por actualización",
            .zhHans: "每次刷新时运行一次",
        ]
        for language in AppLanguage.allCases {
            let body = L10n.string(.usageCursorAlertBody, language: language)
            #expect(perRefresh[language].map { body.contains($0) } == false, "\(language)")
        }
    }

    @Test func providersWhoseBehaviourDidNotChangeKeepTheirGrant() {
        let settings = SwitcherSettings(usageConnections: ["devin", "copilot"])
        #expect(settings.enabledUsageProviders == [.devin, .copilot])
    }

    @Test func savingAGrantWritesItsMarker() {
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.antigravity, .grok], geminiTokenRefresh: false)
                == ["antigravity", "antigravity.v3", "grok", "grok.v2"])
        #expect(SwitcherSettings.usageConnectionsValue(providers: [.gemini], geminiTokenRefresh: true)
                == ["gemini", "gemini.tokenRefresh", "gemini.v2"])
        // What is saved is granted when read back.
        for providers in [Set<UsageProvider>([.antigravity]), [.gemini, .antigravity, .devin, .grok]] {
            let saved = SwitcherSettings.usageConnectionsValue(providers: providers, geminiTokenRefresh: true)
            #expect(SwitcherSettings(usageConnections: saved).enabledUsageProviders == providers)
        }
    }

    @Test func everyConsentProviderHasItsOwnDisclosureNamingWhereRequestsGo() {
        let hosts: [UsageProvider: [String]] = [
            .cursor: ["api2.cursor.sh", "cursor-agent status"],
            .grok: ["cli-chat-proxy.grok.com", "~/.grok/auth.json", "grok usage --json"],
            .gemini: ["cloudcode-pa.googleapis.com", "oauth2.googleapis.com", "~/.gemini/oauth_creds.json"],
            .antigravity: ["agy usage --json", "/usage"],
            .devin: ["server.codeium.com", "devin --version", "credentials.toml"],
            .opencode: ["opencode.ai", "opencode.db", "auth.json", "opencode-go"],
            .copilot: ["api.github.com", "gh auth token", "copilot_internal"],
        ]
        for provider in UsageProvider.allCases {
            guard provider.requiresConsent else {
                #expect(provider.consentBodyKey == nil)
                continue
            }
            let key = provider.consentBodyKey
            #expect(key != nil, "\(provider)")
            guard let key else { continue }
            for language in AppLanguage.allCases {
                let body = L10n.string(key, language: language)
                for fact in hosts[provider] ?? [] {
                    #expect(body.contains(fact), "\(provider) \(language) is missing \(fact)")
                }
            }
        }
        #expect(Set(UsageProvider.allCases.compactMap(\.consentBodyKey)).count == 7)
        for language in AppLanguage.allCases {
            let body = L10n.string(.uiConnectAntigravityBody, language: language)
            #expect(!body.contains("cloudcode-pa.googleapis.com"), "\(language) still names removed quota API")
            #expect(!body.contains("oauth2.googleapis.com"), "\(language) still names removed OAuth host")
        }
    }
}
