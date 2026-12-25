import Foundation

enum AIQuotaProvider: String, Codable, CaseIterable {
    case kimi, deepseek, codex, custom
    var title: String {
        switch self {
        case .kimi: "Kimi Coding Plan"
        case .deepseek: "DeepSeek"
        case .codex: "Codex"
        case .custom: "自定义 API"
        }
    }
}

enum AIQuotaUnit: String, Codable, CaseIterable {
    case CNY, USD, percent, requests, tokens
}

enum AIQuotaAuth: String, Codable, CaseIterable {
    case none, bearer, apiKey
}

struct AIQuotaAccount: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var provider: AIQuotaProvider
    var name = ""
    var address = ""
    var authentication: AIQuotaAuth = .bearer
    var path = "data.remaining"
    var unit: AIQuotaUnit = .CNY
    var threshold: Decimal?

    var title: String { name.isEmpty ? provider.title : name }
    var shortTitle: String {
        if !name.isEmpty { return name }
        switch provider {
        case .kimi: return "Kimi"
        case .custom: return "API"
        default: return provider.title
        }
    }

    var auth: AIQuotaAuth {
        switch provider {
        case .kimi, .deepseek: .bearer
        case .codex: .none
        case .custom: authentication
        }
    }

    var endpoint: String {
        switch provider {
        case .kimi: "https://api.kimi.com/coding/v1/usages"
        case .deepseek: "https://api.deepseek.com/user/balance"
        case .codex: ""
        case .custom: address
        }
    }

    func queryURL() throws -> URL {
        guard endpoint.utf8.count <= 512, !endpoint.contains("@"),
              let url = URL(string: endpoint, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1...65_535).contains(url.port ?? 443) else { throw AIQuotaIssue.invalidAddress }
        if provider == .custom {
            let parts = path.components(separatedBy: ".")
            guard path.utf8.count <= 128, parts.count <= 16,
                  parts.allSatisfy({ part in
                      !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
                  }) else {
                throw AIQuotaIssue.invalidPath
            }
        }
        return url
    }

    func validate() throws {
        guard name.count <= 16, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw AIQuotaIssue.invalidName }
        if let threshold {
            let percent = provider == .kimi || provider == .codex || (provider == .custom && unit == .percent)
            guard threshold.isFinite, threshold >= 0, !percent || threshold <= 100 else {
                throw AIQuotaIssue.invalidThreshold
            }
        }
        if provider != .codex { _ = try queryURL() }
    }

    func validateKey(_ key: String) throws {
        guard auth != .none else { return }
        guard (1...1024).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw AIQuotaIssue.invalidKey
        }
    }
}

struct AIQuotaValue: Equatable, Sendable {
    var amount: Decimal
    var unit: AIQuotaUnit
    var minutes: Int?
    var reset: Date?

    var text: String {
        let digits = switch unit {
        case .CNY, .USD: 2...8
        case .percent: 0...2
        case .requests, .tokens: 0...4
        }
        let base = Decimal.FormatStyle(locale: Locale(identifier: "en_US"))
        let text = amount.formatted(base.precision(.fractionLength(digits)))
        let number = text.count > 13 || (amount != 0 && ["0", "-0", "0.00", "-0.00"].contains(text))
            ? amount.formatted(base.notation(.scientific).precision(.fractionLength(0...3))) : text
        switch unit {
        case .CNY: return "¥" + number
        case .USD: return "$" + number
        case .percent: return amount < 100 && number == "100" ? ">99.99%" : number + "%"
        case .requests: return number + " 次"
        case .tokens: return number + " Token"
        }
    }
}

struct AIQuotaResult: Equatable, Sendable {
    var values: [AIQuotaValue]
    var isAvailable: Bool?
    var nextReset: Date? { values.compactMap(\.reset).min() }

    var summary: AIQuotaValue? {
        guard values.first?.unit == .percent else { return values.first }
        return values.min { $0.amount < $1.amount }
    }
}

enum AIQuotaIssue: String, Error {
    case invalidResult = "请核对结果字段和单位"
    case invalidName = "账户名称最多 16 个字符，请使用单行文字"
    case invalidThreshold = "请输入非负数，百分比最高为 100"
    case expired = "额度窗口已到期，请稍后刷新"
    case capacity = "最多添加 6 个账户"
    case duplicateName = "请换一个账户名称"
    case duplicateCodex = "已连接本机的 Codex 账户"
    case keychain = "无法访问钥匙串，请检查访问权限后重试"
    case saving = "正在更新账户，请稍后再试"
    case privateKey = "请仅在密钥框填写 API 密钥"
    case authentication = "认证失败，请检查密钥和账户权限"
    case insufficient = "服务提示余额不足"
    case rateLimited = "查询过于频繁，请稍后再试"
    case redirect = "服务要求跳转，请填写最终查询地址"
    case network = "暂时无法连接，请稍后重试"
    case invalidAddress = "请输入 HTTPS 地址，移除登录信息、查询参数和片段"
    case invalidPath = "用点号分隔字段名和数组序号，例如 data.items.0.remaining"
    case invalidKey = "请填写有效的 API 密钥"
    case unavailable = "服务暂未提供可用额度"
    case missingCLI = "请安装 Codex 并登录 ChatGPT"
    case missingWindows = "请在 Codex 里用 /status 检查当前账户的用量窗口"
    case codex = "请检查 Codex 版本和 ChatGPT 登录状态"
    case timeout = "查询超时，请稍后再试"
    case oversized = "返回内容过大，请检查查询地址"
}

struct AIQuotaClient: Sendable {
    var http: @Sendable (URLRequest) async throws -> (Int, Data) = { try await AIQuotaHTTP.send($0) }
    var codex = AIQuotaCodex()

    func read(_ account: AIQuotaAccount, key: String) async throws -> AIQuotaResult {
        if account.provider == .codex { return try await codex.read() }
        let url = try account.queryURL()
        try account.validateKey(key)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        switch account.auth {
        case .apiKey: request.setValue(key, forHTTPHeaderField: "X-API-Key")
        case .bearer: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        case .none: break
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let code: Int, body: Data
        do {
            (code, body) = try await http(request)
        } catch let issue as AIQuotaIssue {
            throw issue
        } catch URLError.timedOut {
            throw AIQuotaIssue.timeout
        } catch {
            throw AIQuotaIssue.network
        }
        switch code {
        case 200...299: break
        case 300...399: throw AIQuotaIssue.redirect
        case 401, 403: throw AIQuotaIssue.authentication
        case 402: throw AIQuotaIssue.insufficient
        case 429: throw AIQuotaIssue.rateLimited
        default: throw AIQuotaIssue.network
        }
        switch account.provider {
        case .kimi: return try Self.kimi(body)
        case .deepseek: return try Self.deepSeek(body)
        case .codex: throw AIQuotaIssue.codex
        case .custom: return try Self.custom(body, account)
        }
    }

    private static func custom(_ body: Data, _ account: AIQuotaAccount) throws -> AIQuotaResult {
        var value = try? JSONSerialization.jsonObject(with: body)
        for part in account.path.components(separatedBy: ".") {
            if let array = value as? [Any], let index = Int(part), array.indices.contains(index) {
                value = array[index]
            } else {
                value = (value as? [String: Any])?[part]
            }
        }
        guard let amount = number(value) else { throw AIQuotaIssue.invalidResult }
        switch account.unit {
        case .percent where !(0...100).contains(amount): throw AIQuotaIssue.invalidResult
        case .tokens, .requests:
            guard amount >= 0 else { throw AIQuotaIssue.invalidResult }
        default: break
        }
        return .init(values: [.init(amount: amount, unit: account.unit)])
    }

    private typealias Object = [String: Any]

    static func number(_ value: Any?) -> Decimal? {
        if let decimalString = value as? String { return decimal(decimalString) }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let amount = Decimal(string: number.stringValue, locale: Locale(identifier: "en_US_POSIX")),
              amount.isFinite else { return nil }
        return amount
    }

    private static func kimi(_ body: Data) throws -> AIQuotaResult {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? Object,
              !(root["error"] is Object) else { throw AIQuotaIssue.unavailable }
        let windows = root["usages"] as? Object
        func reset(_ item: Object) -> Date? {
            guard let raw = (item["reset_time"] ?? item["resetTime"]) as? String else { return nil }
            let formatter = ISO8601DateFormatter()
            if raw.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
            return formatter.date(from: raw)
        }
        func ratio(_ key: String, _ camelKey: String, minutes: Int?, fallback: AIQuotaValue? = nil) -> AIQuotaValue? {
            guard let item = (windows?[key] ?? windows?[camelKey]) as? Object,
                  let used = number(item["used_ratio"] ?? item["usedRatio"]), (0...1).contains(used) else {
                return fallback
            }
            let end = reset(item)
            // 占位零值只能用同一周期中的计数修正。
            if used == 0, let fallback, let detailEnd = fallback.reset, let end,
               abs(detailEnd.timeIntervalSince(end)) <= 2 { return fallback }
            return .init(amount: (1 - used) * 100, unit: .percent, minutes: minutes, reset: end)
        }
        func count(_ item: Object?, minutes: Int) -> AIQuotaValue? {
            guard let item, let limit = number(item["limit"]), limit > 0,
                  let remaining = number(item["remaining"]) ?? number(item["used"]).map({ limit - $0 }),
                  (0...limit).contains(remaining) else { return nil }
            return .init(amount: remaining / limit * 100, unit: .percent, minutes: minutes, reset: reset(item))
        }
        // 只认带周期的窗口。月度套餐也会返回无周期标记的顶层 usage。
        var periods: [Int: AIQuotaValue] = [:]
        let factors: [String: Decimal] = ["MINUTE": 1, "HOUR": 60, "DAY": 1_440]
        for entry in root["limits"] as? [Any] ?? [] {
            guard let item = entry as? Object, let window = item["window"] as? Object,
                  let duration = number(window["duration"]), duration > 0, duration <= 527_040,
                  let unit = (window["timeUnit"] ?? window["time_unit"]) as? String else { continue }
            guard let factor = factors[String(unit.trimmingPrefix("TIME_UNIT_"))] else { continue }
            let minutes = NSDecimalNumber(decimal: duration * factor).intValue
            guard (1...527_040).contains(minutes), Decimal(minutes) == duration * factor,
                  periods[minutes] == nil else { continue }
            periods[minutes] = count(item["detail"] as? Object, minutes: minutes)
            guard periods.count <= 16 else { throw AIQuotaIssue.unavailable }
        }
        periods[300] = ratio("limit_5h", "limit5h", minutes: 300, fallback: periods[300])
        // Monthly Coding Plans supersede legacy weekly fields even in a mixed response.
        let monthly = ["limit_month_total", "limitMonthTotal", "limit_month_code", "limitMonthCode"]
            .contains { windows?[$0] is Object }
        periods[10_080] = monthly ? nil : ratio("limit_7d", "limit7d", minutes: 10_080, fallback: periods[10_080])
        var values = periods.keys.sorted().compactMap { periods[$0] }
        if let month = ratio("limit_month_total", "limitMonthTotal", minutes: nil) { values.append(month) }
        guard !values.isEmpty else { throw AIQuotaIssue.unavailable }
        return .init(values: values)
    }

    private static func deepSeek(_ body: Data) throws -> AIQuotaResult {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? Object,
              let available = root["is_available"] as? NSNumber, CFGetTypeID(available) == CFBooleanGetTypeID(),
              let balances = root["balance_infos"] as? [Any] else { throw AIQuotaIssue.unavailable }
        var seen = Set<AIQuotaUnit>()
        let values = balances.compactMap { item -> AIQuotaValue? in
            guard let balance = item as? Object, let currency = balance["currency"] as? String,
                  let unit = AIQuotaUnit(rawValue: currency), unit == .CNY || unit == .USD,
                  let value = balance["total_balance"] as? String, let amount = decimal(value),
                  seen.insert(unit).inserted else { return nil }
            return AIQuotaValue(amount: amount, unit: unit)
        }
        guard !values.isEmpty else { throw AIQuotaIssue.unavailable }
        return AIQuotaResult(values: values, isAvailable: available.boolValue)
    }

    private static func decimal(_ string: String) -> Decimal? {
        guard string.utf8.count <= 38, string.wholeMatch(of: /-?[0-9]+(?:\.[0-9]+)?/) != nil else { return nil }
        return Decimal(string: string, locale: Locale(identifier: "en_US_POSIX"))
    }
}
