import CryptoKit
import Foundation
import LabelPlusEngine

enum ScriptConversionAPI: String, Codable, CaseIterable, Identifiable {
    case systemLocal = "system_local"
    case fanhuaji = "fanhuaji"
    case baiduTranslate = "baidu_translate"

    var id: String { rawValue }

    var displayName: String {
        localizedName(for: .zhHans)
    }

    func localizedName(for language: AppLanguage) -> String {
        switch self {
        case .systemLocal: return L10n.t("enum.script_api.local", language: language)
        case .fanhuaji: return L10n.t("enum.script_api.fanhuaji", language: language)
        case .baiduTranslate: return L10n.t("enum.script_api.baidu", language: language)
        }
    }
}

enum ScriptConversionDirection: String, Sendable {
    case toSimplified
    case toTraditional

    var displayName: String {
        switch self {
        case .toSimplified: return "繁体转简体"
        case .toTraditional: return "简体转繁体"
        }
    }
}

enum ScriptConversionError: LocalizedError {
    case missingBaiduCredentials
    case invalidEndpoint
    case httpError(Int)
    case apiError(String)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .missingBaiduCredentials:
            return "尚未配置百度翻译 APP ID 或密钥，请在「设置 → 工具」中填写后重试（或切换为本地离线转换 / 繁化姬）。"
        case .invalidEndpoint:
            return "转换服务地址无效。"
        case .httpError(let code):
            return "转换服务请求失败（HTTP \(code)）。"
        case .apiError(let msg):
            return "转换接口返回错误：\(msg)"
        case .malformedResponse:
            return "转换接口返回数据格式异常或条目数量不匹配。"
        }
    }
}

/// Converts Simplified <-> Traditional Chinese via local macOS ICU, Fanhuaji API, or Baidu Translate API.
enum ScriptConversionService {
    private static let fanhuajiEndpoint = "https://api.zhconvert.org/convert"
    private static let baiduEndpoint = "https://fanyi-api.baidu.com/api/trans/vip/translate"
    private static let fanhuajiChunkDelimiter = "\n<<<LP_CHUNK_SEP_9F3A>>>\n"

    static func convertBatch(
        texts: [String],
        direction: ScriptConversionDirection,
        api: ScriptConversionAPI,
        baiduAppId: String? = nil,
        baiduSecretKey: String? = nil
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }

        switch api {
        case .systemLocal:
            return texts.map { convertLocally($0, direction: direction) }
        case .fanhuaji:
            return try await convertChunkedForFanhuaji(texts: texts, maxChunkChars: 2400) { joined in
                try await callFanhuaji(text: joined, direction: direction)
            }
        case .baiduTranslate:
            let appId = baiduAppId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let secretKey = baiduSecretKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !appId.isEmpty, !secretKey.isEmpty else {
                throw ScriptConversionError.missingBaiduCredentials
            }
            return try await convertViaBaiduLineSlots(texts: texts, maxChunkChars: 1800) { lines in
                try await callBaiduLines(
                    lines: lines,
                    direction: direction,
                    appId: appId,
                    secretKey: secretKey
                )
            }
        }
    }

    static func convertLocally(_ text: String, direction: ScriptConversionDirection) -> String {
        guard !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        let transformId: CFString = (direction == .toSimplified)
            ? ("Traditional-Simplified" as CFString)
            : ("Simplified-Traditional" as CFString)
        CFStringTransform(mutable, nil, transformId, false)
        return mutable as String
    }

    /// Splits labels into individual lines, sends ONLY non-empty lines to Baidu in batches (matching Baidu's
    /// 1:1 `trans_result` line contract without fragile magic delimiters), and reassembles preserving all blank lines.
    static func convertViaBaiduLineSlots(
        texts: [String],
        maxChunkChars: Int = 1800,
        sendLines: ([String]) async throws -> [String]
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }

        var labelLines: [[String]] = texts.map {
            $0.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
        }

        struct LineSlot {
            let labelIndex: Int
            let lineIndex: Int
            let text: String
        }

        var slots: [LineSlot] = []
        for (labelIdx, lines) in labelLines.enumerated() {
            for (lineIdx, line) in lines.enumerated() {
                if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    slots.append(LineSlot(labelIndex: labelIdx, lineIndex: lineIdx, text: line))
                }
            }
        }

        var batchSlots: [LineSlot] = []
        var batchChars = 0

        func flushBatch() async throws {
            guard !batchSlots.isEmpty else { return }
            let translated = try await sendLines(batchSlots.map(\.text))
            guard translated.count == batchSlots.count else {
                throw ScriptConversionError.malformedResponse
            }
            for (slot, dst) in zip(batchSlots, translated) {
                labelLines[slot.labelIndex][slot.lineIndex] = dst
            }
            batchSlots.removeAll(keepingCapacity: true)
            batchChars = 0
        }

        for slot in slots {
            let added = slot.text.count + 1
            if !batchSlots.isEmpty && (batchChars + added > maxChunkChars) {
                try await flushBatch()
            }
            batchSlots.append(slot)
            batchChars += added
        }
        try await flushBatch()

        return labelLines.map { $0.joined(separator: "\n") }
    }

    // MARK: - Chunking & Remote APIs

    private static func convertChunkedForFanhuaji(
        texts: [String],
        maxChunkChars: Int,
        remoteCall: (String) async throws -> String
    ) async throws -> [String] {
        var results = texts
        var currentIndices: [Int] = []
        var currentBatch: [String] = []
        var currentLength = 0

        func flushBatch() async throws {
            guard !currentBatch.isEmpty else { return }
            let joined = currentBatch.joined(separator: fanhuajiChunkDelimiter)
            let convertedJoined = try await remoteCall(joined)
            let parts = convertedJoined.components(separatedBy: fanhuajiChunkDelimiter)
            guard parts.count == currentBatch.count else {
                throw ScriptConversionError.malformedResponse
            }
            for (idx, converted) in zip(currentIndices, parts) {
                results[idx] = converted
            }
            currentIndices.removeAll(keepingCapacity: true)
            currentBatch.removeAll(keepingCapacity: true)
            currentLength = 0
        }

        for (index, text) in texts.enumerated() {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }
            let addedLength = text.count + fanhuajiChunkDelimiter.count
            if !currentBatch.isEmpty && (currentLength + addedLength > maxChunkChars) {
                try await flushBatch()
            }
            currentIndices.append(index)
            currentBatch.append(text)
            currentLength += addedLength
        }
        try await flushBatch()
        return results
    }

    private static func callFanhuaji(text: String, direction: ScriptConversionDirection) async throws -> String {
        guard let url = URL(string: fanhuajiEndpoint) else {
            throw ScriptConversionError.invalidEndpoint
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let converterName = direction == .toSimplified ? "Simplified" : "Traditional"
        let bodyParams = [
            "text": text,
            "converter": converterName,
            "ignoreTextStyles": "<<<LP_CHUNK_SEP_9F3A>>>",
        ]
        request.httpBody = formEncodedBody(bodyParams)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ScriptConversionError.httpError(http.statusCode)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ScriptConversionError.malformedResponse
        }
        if let code = json["code"] as? Int, code != 0 {
            let msg = (json["msg"] as? String) ?? "code \(code)"
            throw ScriptConversionError.apiError(msg)
        }
        guard let dataObj = json["data"] as? [String: Any],
              let converted = dataObj["text"] as? String else {
            throw ScriptConversionError.malformedResponse
        }
        return converted
    }

    private static func callBaiduLines(
        lines: [String],
        direction: ScriptConversionDirection,
        appId: String,
        secretKey: String
    ) async throws -> [String] {
        guard let url = URL(string: baiduEndpoint) else {
            throw ScriptConversionError.invalidEndpoint
        }
        let queryText = lines.joined(separator: "\n")
        let salt = String(Int.random(in: 100000...999999))
        let signInput = "\(appId)\(queryText)\(salt)\(secretKey)"
        let digest = Insecure.MD5.hash(data: Data(signInput.utf8))
        let sign = digest.map { String(format: "%02x", $0) }.joined()

        let fromLang = direction == .toSimplified ? "cht" : "zh"
        let toLang = direction == .toSimplified ? "zh" : "cht"

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncodedBody([
            "q": queryText,
            "from": fromLang,
            "to": toLang,
            "appid": appId,
            "salt": salt,
            "sign": sign,
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ScriptConversionError.httpError(http.statusCode)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ScriptConversionError.malformedResponse
        }
        if let errCode = json["error_code"] as? String {
            let errMsg = (json["error_msg"] as? String) ?? errCode
            throw ScriptConversionError.apiError("\(errCode): \(errMsg)")
        }
        guard let items = json["trans_result"] as? [[String: Any]] else {
            throw ScriptConversionError.malformedResponse
        }
        let dsts = items.compactMap { $0["dst"] as? String }
        guard dsts.count == lines.count else {
            throw ScriptConversionError.malformedResponse
        }
        return dsts
    }

    private static func formEncodedBody(_ params: [String: String]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let encoded = params.map { key, value -> String in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return encoded.data(using: .utf8)
    }
}
