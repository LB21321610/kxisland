//
//  QuotaSourceCatalog.swift
//  boringNotch
//
//  kxisland: the AI services that can be added in Settings > AI > Usage: where
//  each one is, how it is asked and what it can tell. Foundation only, so
//  tools/dev/quota-tests can use it without the app.
//
//  A service is listed only when its balance can be read with a key, or with
//  the login its own command-line tool or app keeps on this Mac. Browser cookies are
//  never read, so services that show the balance on their website only are not
//  here (Alibaba, Volcengine, Groq, Perplexity, SiliconFlow...).
//

import Foundation

/// What the user can add in Settings > AI > Usage. The raw values are stored.
enum QuotaSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    // The user's own address
    /// A relay site; which back end it runs is found out on the first read.
    case relay
    case liteLLM
    /// Any address that answers with JSON; the user names the fields.
    case custom

    // Plans, counted in windows
    case antigravity
    case geminiCLI
    case grokCLI
    case miMoPlanCN
    case miMoPlanSGP
    case kimiCodeCN
    case kimiCodeGlobal
    case miniMaxCN
    case miniMaxGlobal
    case zhipuCN
    case zaiGlobal
    case stepPlan
    case copilot
    case openCodeGo
    case mistral
    case synthetic
    case elevenLabs

    // Prepaid money
    case deepSeek
    /// DeepSeek with the API key saved in DeepSeek Harness.
    case deepSeekHarness
    case moonshotCN
    case moonshotGlobal
    case miMoAPI
    case xAI
    case stepFun
    case openRouter
    case vercel
    case zenMux
    case novita
    case ppio
    case deepInfra
    case venice
    case poe
    case aimlAPI

    // No balance to ask for
    case openAI
    case anthropic
    case geminiAPI

    var id: String { rawValue }

    /// The sections of the type menu.
    enum Group: CaseIterable, Sendable {
        case ownAddress, plan, balance, spending
    }

    var group: Group {
        switch self {
        case .relay, .liteLLM, .custom: return .ownAddress
        case .antigravity, .geminiCLI, .grokCLI, .miMoPlanCN, .miMoPlanSGP, .kimiCodeCN, .kimiCodeGlobal,
             .miniMaxCN, .miniMaxGlobal, .zhipuCN, .zaiGlobal, .stepPlan, .copilot, .openCodeGo, .mistral,
             .synthetic, .elevenLabs: return .plan
        case .deepSeek, .deepSeekHarness, .moonshotCN, .moonshotGlobal, .miMoAPI, .xAI, .stepFun, .openRouter, .vercel, .zenMux,
             .novita, .ppio, .deepInfra, .venice, .poe, .aimlAPI: return .balance
        case .openAI, .anthropic, .geminiAPI: return .spending
        }
    }

    /// The service's own address; nil when the user has to type one.
    var officialBase: URL? {
        let address: String
        switch self {
        case .relay, .liteLLM, .custom: return nil
        // Not an address the key goes to: the command-line tool does the asking.
        case .antigravity: address = "https://antigravity.google"
        case .geminiCLI: address = "https://cloudcode-pa.googleapis.com"
        case .grokCLI: address = "https://cli-chat-proxy.grok.com"
        case .miMoPlanCN: address = "https://token-plan-cn.xiaomimimo.com"
        case .miMoPlanSGP: address = "https://token-plan-sgp.xiaomimimo.com"
        case .miMoAPI: address = "https://api.xiaomimimo.com"
        case .kimiCodeCN: address = "https://api.kimi.com"
        case .kimiCodeGlobal: address = "https://api.kimi.ai"
        case .miniMaxCN: address = "https://api.minimax.cn"
        case .miniMaxGlobal: address = "https://api.minimax.io"
        case .zhipuCN: address = "https://open.bigmodel.cn"
        case .zaiGlobal: address = "https://api.z.ai"
        case .stepPlan, .stepFun: address = "https://api.stepfun.com"
        case .copilot: address = "https://api.github.com"
        case .openCodeGo: address = "https://opencode.ai"
        case .mistral: address = "https://api.mistral.ai"
        case .synthetic: address = "https://api.synthetic.new"
        case .elevenLabs: address = "https://api.elevenlabs.io"
        case .deepSeek, .deepSeekHarness: address = "https://api.deepseek.com"
        case .moonshotCN: address = "https://api.moonshot.cn"
        case .moonshotGlobal: address = "https://api.moonshot.ai"
        case .xAI: address = "https://management-api.x.ai"
        case .openRouter: address = "https://openrouter.ai"
        case .vercel: address = "https://ai-gateway.vercel.sh"
        case .zenMux: address = "https://zenmux.ai"
        case .novita: address = "https://api.novita.ai"
        case .ppio: address = "https://api.ppio.com"
        case .deepInfra: address = "https://api.deepinfra.com"
        case .venice: address = "https://api.venice.ai"
        case .poe: address = "https://api.poe.com"
        case .aimlAPI: address = "https://api.aimlapi.com"
        case .openAI: address = "https://api.openai.com"
        case .anthropic: address = "https://api.anthropic.com"
        case .geminiAPI: address = "https://generativelanguage.googleapis.com"
        }
        return URL(string: address)
    }

    /// False: the service's command-line tool or app is logged in on this Mac,
    /// and that login is used. It is only ever sent to the official address.
    var usesKey: Bool {
        switch self {
        case .antigravity, .geminiCLI, .grokCLI, .deepSeekHarness: return false
        default: return true
        }
    }

    /// An official service that may be asked through another address (a proxy).
    var allowsOtherAddress: Bool { usesKey && officialBase != nil }

    /// ISO codes, for a service whose account holds a separate balance in each
    /// of several currencies; empty when there is only one.
    var currencies: [String] {
        switch self {
        case .deepSeek, .deepSeekHarness: return ["USD", "CNY"]
        case .venice: return ["USD", "DIEM"]
        default: return []
        }
    }

    /// Whether an amount to be told below makes sense: plans have windows.
    var hasBalance: Bool {
        switch self {
        case .geminiAPI: return false
        default: return group != .plan
        }
    }

    /// The service only tells what was spent; what is left needs the user's budget.
    var needsBudget: Bool { self == .openAI || self == .anthropic }

    var needsTeam: Bool { self == .xAI }

    /// How often it is read. Starting a command-line tool costs more than a request.
    var interval: TimeInterval { self == .antigravity ? 15 * 60 : 5 * 60 }

    /// A read this recent is not repeated because the Usage tab opened.
    var freshFor: TimeInterval { self == .antigravity ? 5 * 60 : 60 }
}

/// What a source needs besides its address and key. Holds no secrets: it is
/// stored in UserDefaults.
struct QuotaSourceOptions: Codable, Equatable, Sendable {
    /// Which header carries the key (custom sources).
    enum KeyHeader: String, Codable, CaseIterable, Sendable {
        case bearer
        case xAPIKey
        case apiKey

        var header: String {
            switch self {
            case .bearer: return "Authorization: Bearer"
            case .xAPIKey: return "x-api-key"
            case .apiKey: return "api-key"
            }
        }
    }

    /// The xAI team the management key belongs to.
    var team: String?
    /// What may be spent in a month, for a service that only tells the spending.
    var budget: Double?

    // Custom sources: where the numbers are in the answer, as "data.balance" or
    // "balances.0.amount".
    var keyHeader: KeyHeader?
    var remainingPath: String?
    var usedPath: String?
    var totalPath: String?
    /// The amounts are divided by this (some services answer in cents).
    var divisor: Double?
    /// ISO code; nil: the site's own unit, shown as a plain number.
    var currency: String?

    var isEmpty: Bool { self == QuotaSourceOptions() }

    /// A team ID goes into the address, so nothing but an ID may be in it.
    static func normalizeTeam(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 64,
              text.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }) else { return nil }
        return text
    }
}

extension QuotaSourceKind {
    /// The service's icon in Assets (AIIcons); nil when there is none.
    /// `backend`: what a relay was found to run.
    func iconName(backend: QuotaRelayBackend? = nil) -> String? {
        switch self {
        case .relay:
            switch backend {
            case .newAPI: return "newapi"
            case .sub2API: return "sub2api"
            case .oneAPI, nil: return nil
            }
        case .liteLLM, .custom, .synthetic: return nil
        case .antigravity: return "antigravity"
        case .geminiCLI, .geminiAPI: return "gemini"
        case .grokCLI: return "grok"
        // MiMo's own is two lines of small text, too small to read here.
        case .miMoPlanCN, .miMoPlanSGP, .miMoAPI: return "xiaomi"
        case .kimiCodeCN, .kimiCodeGlobal: return "kimi"
        case .miniMaxCN, .miniMaxGlobal: return "minimax"
        case .zhipuCN: return "zhipu"
        case .zaiGlobal: return "zai"
        case .stepPlan, .stepFun: return "stepfun"
        case .copilot: return "githubcopilot"
        case .openCodeGo: return "opencode"
        case .mistral: return "mistral"
        case .elevenLabs: return "elevenlabs"
        case .deepSeek, .deepSeekHarness: return "deepseek"
        case .moonshotCN, .moonshotGlobal: return "moonshot"
        case .xAI: return "xai"
        case .openRouter: return "openrouter"
        case .vercel: return "vercel"
        case .zenMux: return "zenmux"
        case .novita: return "novita"
        case .ppio: return "ppio"
        case .deepInfra: return "deepinfra"
        case .venice: return "venice"
        case .poe: return "poe"
        case .aimlAPI: return "aimlapi"
        case .openAI: return "openai"
        case .anthropic: return "anthropic"
        }
    }
}
