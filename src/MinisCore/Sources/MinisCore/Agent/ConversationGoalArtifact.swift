import CryptoKit
import Foundation

/// A file a goal completion delivers, registered by workspace-relative path,
/// its resolved location and the SHA-256 of its content at submission.
/// Text-only goals register none.
public struct ConversationGoalArtifact: Codable, Hashable, Sendable {
    public let path: String
    public let location: String
    public let sha256: String

    public init(path: String, location: String, sha256: String) {
        self.path = path
        self.location = location
        self.sha256 = sha256
    }

    /// Evidence entries named `file:<relative path>` register a delivered file.
    public static let evidencePrefix = "file:"
    /// Largest file the app hashes for a registration.
    public static let maximumBytes = 64 * 1024 * 1024
    /// Registered text files up to this size are shown to the reviewer in full.
    public static let reviewTextBytes = 8 * 1024

    public enum RegistrationError: Error, Equatable, Sendable {
        case invalidPath(String)
        case missing([String])
        /// The file could not be read completely; a partial read is never registered.
        case unreadable([String])
        case tooLarge(String, Int)
    }

    /// The outcome of reading one file to the end.
    public enum Reading: Equatable, Sendable {
        case complete(sha256: String, bytes: Int)
        case missing
        case unreadable
        case tooLarge(Int)
    }

    /// Paths named by `file:` evidence keys, in a stable order.
    public static func paths(fromEvidenceKeys keys: some Sequence<String>) -> [String] {
        keys.compactMap { key -> String? in
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix(evidencePrefix) else { return nil }
            return normalized(String(trimmed.dropFirst(evidencePrefix.count)))
        }.sorted()
    }

    /// Files the user's own objective asks to be delivered, such as `greet.txt`
    /// in “请交付 greet.txt”. A file the objective only mentions for reading,
    /// explaining or reference (“参考 README.txt”, “解释 README.md 的用途”) is
    /// not a deliverable. A verb written directly against a file name
    /// (“请交付greet.txt”) is not taken as part of the name.
    public static func namedPaths(in objective: String) -> [String] {
        let pattern = #"(?<![\p{L}\p{N}_./:-])((?:[\p{L}\p{N}_-]+/)*[\p{L}\p{N}_-][\p{L}\p{N}_.-]*\.[A-Za-z][A-Za-z0-9]{0,7})(?![A-Za-z0-9_/-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = objective as NSString
        let addresses = (try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.-]*://\S+"#))?
            .matches(in: objective, range: NSRange(location: 0, length: text.length))
            .map(\.range) ?? []
        var names = Set<String>()
        for match in regex.matches(in: objective, range: NSRange(location: 0, length: text.length)) {
            var range = match.range(at: 1)
            // Skip web addresses and e-mail domains.
            if range.location >= 1, text.substring(with: NSRange(location: range.location - 1, length: 1)) == "@" { continue }
            if addresses.contains(where: { NSIntersectionRange($0, range).length > 0 }) { continue }
            range = withoutLeadingVerb(range, in: text)
            guard role(at: range.location, in: text) == .deliverable else { continue }
            let name = normalized(text.substring(with: range))
            if !name.isEmpty, name.count <= 1024 { names.insert(name) }
        }
        return names.sorted()
    }

    private enum Role { case deliverable, reference }

    /// Words that make the file after them a deliverable.
    private static let deliverableWords = [
        "交付", "提交", "修改", "改成", "改为", "改写", "改", "编辑", "更新", "保存", "存为",
        "创建", "新建", "生成", "写入", "写", "撰写", "编写", "输出", "产出", "补全", "补充",
        "完善", "实现", "修复", "重写", "整理成", "做成",
    ]
    /// Words that make the file after them something to read, not to deliver.
    private static let referenceWords = [
        "参考", "参照", "依据", "根据", "按照", "对照", "阅读", "读一下", "读取", "查看", "看看",
        "看一下", "解释", "讲解", "介绍", "了解", "分析", "总结",
        "只读", "不改", "不修改", "不要改", "不要修改", "别改", "别修改", "无需修改", "不用改",
        "不用修改", "不得修改", "勿改", "勿修改",
    ]
    /// Reference cues that cover every file in their clause, wherever they sit.
    private static let clauseReferenceWords = [
        "参考", "参照", "只读", "仅供参考", "不改", "不修改", "不要改", "不要修改", "别改",
        "别修改", "无需修改", "不用改", "不用修改", "不得修改", "勿改", "勿修改",
    ]
    private static let clauseBreaks = Set("，,。；;！!？?\n")

    /// “请交付greet.txt” matches as one run; drop the Chinese words in front
    /// when they end in a known verb and an ASCII name follows directly.
    private static func withoutLeadingVerb(_ range: NSRange, in text: NSString) -> NSRange {
        let token = text.substring(with: range)
        let scalars = Array(token.unicodeScalars)
        var split = 0
        while split < scalars.count, scalars[split].properties.isIdeographic { split += 1 }
        guard split > 0, split < scalars.count, scalars[split].isASCII,
              scalars[split].properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalars[split]) else { return range }
        let prefix = String(String.UnicodeScalarView(scalars[..<split]))
        guard (deliverableWords + referenceWords).contains(where: { prefix.hasSuffix($0) }) else { return range }
        let cut = (prefix as NSString).length
        return NSRange(location: range.location + cut, length: range.length - cut)
    }

    /// The nearest verb before the file in its clause decides; with none
    /// before it, a reference cue anywhere in the clause makes it reference,
    /// otherwise a named file is a deliverable.
    private static func role(at location: Int, in text: NSString) -> Role {
        let full = text as String
        let utf16 = Array(full.utf16)
        var start = location
        while start > 0, let scalar = Unicode.Scalar(utf16[start - 1]), !clauseBreaks.contains(Character(scalar)) { start -= 1 }
        var end = location
        while end < utf16.count, let scalar = Unicode.Scalar(utf16[end]), !clauseBreaks.contains(Character(scalar)) { end += 1 }
        let before = text.substring(with: NSRange(location: start, length: location - start)) as NSString
        var best: (end: Int, length: Int, role: Role)?
        for (words, role) in [(deliverableWords, Role.deliverable), (referenceWords, Role.reference)] {
            for word in words {
                let found = before.range(of: word, options: .backwards)
                guard found.location != NSNotFound else { continue }
                let candidate = (end: found.location + found.length, length: found.length, role: role)
                if best == nil || candidate.end > best!.end || (candidate.end == best!.end && candidate.length > best!.length) {
                    best = candidate
                }
            }
        }
        if let best { return best.role }
        let clause = text.substring(with: NSRange(location: start, length: end - start))
        return clauseReferenceWords.contains(where: { clause.contains($0) }) ? .reference : .deliverable
    }

    static func normalized(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespaces)
        while value.hasPrefix("./") { value.removeFirst(2) }
        return value
    }

    /// Hashes each registered path inside the workspace. Every path must name a
    /// regular file within the root, after resolving links, read to its end.
    public static func register(paths: [String], workspaceRoot: URL) throws -> [ConversationGoalArtifact] {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        var missing: [String] = []
        var unreadable: [String] = []
        var artifacts: [ConversationGoalArtifact] = []
        for path in Set(paths.map(normalized)).sorted() {
            guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), path.count <= 1024 else {
                throw RegistrationError.invalidPath(path)
            }
            let file = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
            guard file.path.hasPrefix(root.path + "/") else { throw RegistrationError.invalidPath(path) }
            switch read(file) {
            case .complete(let digest, _):
                artifacts.append(.init(path: path, location: file.path, sha256: digest))
            case .missing: missing.append(path)
            case .unreadable: unreadable.append(path)
            case .tooLarge(let size): throw RegistrationError.tooLarge(path, size)
            }
        }
        guard missing.isEmpty else { throw RegistrationError.missing(missing) }
        guard unreadable.isEmpty else { throw RegistrationError.unreadable(unreadable) }
        return artifacts
    }

    /// The registration as it stands now; a file that is missing or cannot be
    /// read to its end gets an empty digest, which never matches.
    public static func current(_ artifacts: [ConversationGoalArtifact]) -> [ConversationGoalArtifact] {
        artifacts.map { artifact in
            let digest: String
            if case .complete(let value, _) = read(URL(fileURLWithPath: artifact.location)) { digest = value } else { digest = "" }
            return .init(path: artifact.path, location: artifact.location, sha256: digest)
        }
    }

    /// The SHA-256 of a file read completely, or nil when it cannot be.
    public static func currentDigest(atLocation location: String) -> String? {
        if case .complete(let digest, _) = read(URL(fileURLWithPath: location)) { return digest }
        return nil
    }

    /// Full text of a small registered UTF-8 file, only if it still has the
    /// registered content; nil for larger, binary, changed or unreadable files.
    public static func reviewText(for artifact: ConversationGoalArtifact) -> String? {
        let file = URL(fileURLWithPath: artifact.location)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= reviewTextBytes,
              let data = try? Data(contentsOf: file), data.count == size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == artifact.sha256,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    /// Reads to the end, distinguishing a read failure from the end of the file.
    static func read(_ file: URL) -> Reading {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else {
            return FileManager.default.fileExists(atPath: file.path) ? .unreadable : .missing
        }
        let expected = values.fileSize ?? 0
        guard expected <= maximumBytes else { return .tooLarge(expected) }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return .unreadable }
        defer { try? handle.close() }
        var hasher = SHA256()
        var total = 0
        do {
            while true {
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
                total += chunk.count
                guard total <= maximumBytes else { return .tooLarge(total) }
                hasher.update(data: chunk)
            }
        } catch {
            return .unreadable
        }
        return .complete(sha256: hasher.finalize().map { String(format: "%02x", $0) }.joined(), bytes: total)
    }
}
