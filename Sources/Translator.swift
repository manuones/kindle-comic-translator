import Foundation

struct TranslatedBubble {
    let bubble: DetectedBubble
    let chineseText: String
}

enum TranslatorError: LocalizedError {
    case missingAPIKey
    case invalidURL(String)
    case httpError(Int, String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 API Key，请点击菜单栏「设置 API 与参数...」填写"
        case .invalidURL(let url):
            return "无效的 API Base URL: \(url)"
        case .httpError(let code, let body):
            let preview = String(body.prefix(180))
            return "API 请求失败 (HTTP \(code)): \(preview)"
        case .invalidResponse(let msg):
            return "模型返回格式解析失败: \(msg)"
        }
    }
}

actor ComicTranslator {
    private struct ContextPair {
        let en: String
        let zh: String
    }

    private struct LLMTranslationItem: Decodable {
        let id: Int
        let zh: String?
        let skip: Bool?
    }

    private struct LLMTranslationEnvelope: Decodable {
        let translations: [LLMTranslationItem]
    }

    private struct ChatRequest: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Message]
        let temperature: Double
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
            }
            let message: Message
        }
        let choices: [Choice]
    }

    private var contextHistory: [ContextPair] = []
    private var cache: [String: [Int: String]] = [:] // cacheKey -> [bubbleId: zh]

    func clearContext() {
        contextHistory.removeAll()
        cache.removeAll()
    }

    func translate(bubbles: [DetectedBubble], config: AppConfig) async throws -> [TranslatedBubble] {
        guard !bubbles.isEmpty else { return [] }

        let apiKey = config.effectiveAPIKey
        let baseURL = config.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLocalOllama = baseURL.contains("localhost") || baseURL.contains("127.0.0.1")
        if apiKey.isEmpty && !isLocalOllama {
            throw TranslatorError.missingAPIKey
        }

        // Check in-memory cache by exact text sequence
        let cacheKey = bubbles.map { "\($0.id):\($0.englishText)" }.joined(separator: "||")
        if let cachedMap = cache[cacheKey] {
            return bubbles.compactMap { b in
                guard let zh = cachedMap[b.id], !zh.isEmpty else { return nil }
                return TranslatedBubble(bubble: b, chineseText: zh)
            }
        }

        let endpointStr = baseURL.hasSuffix("/")
            ? "\(baseURL)chat/completions"
            : "\(baseURL)/chat/completions"
        guard let url = URL(string: endpointStr) else {
            throw TranslatorError.invalidURL(endpointStr)
        }

        let systemPrompt = """
        你是一名资深欧美漫画/图像小说汉化翻译。请将用户给出的英文漫画对话气泡与旁白框翻译为自然、地道、口语化的简体中文。
        规则：
        1. 译文需简洁精炼，适合直接放回原漫画气泡内显示，不要啰嗦，不要添加注释或解释。
        2. 准确传达美漫常见的反讽、俚语、双关和人物情绪；保持与前文上下文的人称和术语一致。
        3. 如果某条内容纯粹是拟声词/音效字（如 BOOM、CRACK、WHOOSH）、页码或无关的软件界面按钮字，请将 "skip" 设为 true。
        4. 严格只输出合法 JSON，格式如下（不要包含 markdown 代码块标记）：
        {"translations":[{"id":1,"zh":"中文译文","skip":false}]}
        """

        var userParts: [String] = []
        if !contextHistory.isEmpty {
            let ctxLines = contextHistory.map { "- \($0.en) => \($0.zh)" }.joined(separator: "\n")
            userParts.append("【前文上下文参考（仅供保持人称与术语一致，无需重复翻译）】\n\(ctxLines)")
        }

        let currentLines = bubbles.map { "[\($0.id)] \($0.englishText)" }.joined(separator: "\n")
        userParts.append("【当前分格需要翻译的气泡】\n\(currentLines)")
        let userPrompt = userParts.joined(separator: "\n\n")

        let payload = ChatRequest(
            model: config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: [
                .init(role: "system", content: systemPrompt),
                .init(role: "user", content: userPrompt)
            ],
            temperature: 0.3
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 18
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranslatorError.httpError(http.statusCode, body)
        }

        let chatResp = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let rawContent = chatResp.choices.first?.message.content else {
            throw TranslatorError.invalidResponse("Empty choices")
        }

        let items = try parseTranslationsJSON(rawContent)
        var resultMap: [Int: String] = [:]
        for item in items {
            if item.skip == true { continue }
            if let zh = item.zh?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
                resultMap[item.id] = zh
            }
        }

        // Update cache (keep bounded)
        if cache.count > 200 {
            cache.removeAll()
        }
        cache[cacheKey] = resultMap

        // Update rolling context
        let maxCtx = max(0, config.contextWindowSize)
        if maxCtx > 0 {
            for b in bubbles {
                if let zh = resultMap[b.id] {
                    contextHistory.append(ContextPair(en: b.englishText, zh: zh))
                }
            }
            if contextHistory.count > maxCtx {
                contextHistory.removeFirst(contextHistory.count - maxCtx)
            }
        }

        return bubbles.compactMap { b in
            guard let zh = resultMap[b.id] else { return nil }
            return TranslatedBubble(bubble: b, chineseText: zh)
        }
    }

    func testConnection(config: AppConfig) async -> Result<String, Error> {
        let sample = DetectedBubble(
            id: 1,
            normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.1),
            englishText: "BEAR WITH ME - I'M ABOUT TO GET PRETENTIOUS.",
            backgroundColor: RGBColor(r: 1, g: 1, b: 1),
            lineCount: 2
        )
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let savedCache = cache
            let savedCtx = contextHistory
            cache.removeAll()
            let res = try await translate(bubbles: [sample], config: config)
            cache = savedCache
            contextHistory = savedCtx
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            let zh = res.first?.chineseText ?? "(空)"
            return .success("连接成功 (\(ms) ms)\n示例译文：\(zh)")
        } catch {
            return .failure(error)
        }
    }

    private func parseTranslationsJSON(_ raw: String) throws -> [LLMTranslationItem] {
        // Strip markdown fences if present
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract outermost {...} if model included extra prose
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }

        guard let jsonData = cleaned.data(using: .utf8) else {
            throw TranslatorError.invalidResponse("Non-UTF8 content")
        }

        if let env = try? JSONDecoder().decode(LLMTranslationEnvelope.self, from: jsonData) {
            return env.translations
        }
        if let arr = try? JSONDecoder().decode([LLMTranslationItem].self, from: jsonData) {
            return arr
        }
        throw TranslatorError.invalidResponse(String(cleaned.prefix(200)))
    }
}
