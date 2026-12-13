import AppKit

/// 更新源：本项目自己的两个仓库（界面样式与 NotePlus+ 桌面端一致，数据各用各的）
enum NPUpdateSource: String, CaseIterable {
    case gitee
    case github

    var title: String {
        switch self {
        case .gitee: return "Gitee"
        case .github: return "GitHub"
        }
    }

    /// owner/repo
    var slug: String {
        switch self {
        case .gitee: return "jingxuehui/note-plus"
        case .github: return "jingxuehui/NotePlus"
        }
    }

    var repoURL: URL {
        switch self {
        case .gitee: return URL(string: "https://gitee.com/jingxuehui/note-plus")!
        case .github: return URL(string: "https://github.com/jingxuehui/NotePlus")!
        }
    }

    var releasesPageURL: URL {
        switch self {
        case .gitee: return URL(string: "https://gitee.com/jingxuehui/note-plus/releases")!
        case .github: return URL(string: "https://github.com/jingxuehui/NotePlus/releases")!
        }
    }

    /// Release 列表接口
    var releasesAPI: URL {
        switch self {
        case .gitee:
            return URL(string: "https://gitee.com/api/v5/repos/jingxuehui/note-plus/releases?per_page=100")!
        case .github:
            return URL(string: "https://api.github.com/repos/jingxuehui/NotePlus/releases?per_page=100")!
        }
    }

    func pageURL(for tag: String) -> URL {
        switch self {
        case .gitee:
            return URL(string: "https://gitee.com/jingxuehui/note-plus/releases/tag/\(tag)") ?? releasesPageURL
        case .github:
            return URL(string: "https://github.com/jingxuehui/NotePlus/releases/tag/\(tag)") ?? releasesPageURL
        }
    }

    /// Release 里没带 html_url 时用它拼发布页（Gitee 接口就不返回 html_url）
    func resolvedPageURL(raw: String?, tag: String) -> URL {
        if let raw, let url = URL(string: raw) { return url }
        return pageURL(for: tag)
    }
}

/// 更新检查：从自己的 Gitee / GitHub 仓库拉 Release 列表（没有 Release 时回落到 CHANGELOG.md），
/// 与本地 `CFBundleShortVersionString` 比对；并可下载 dmg 到「下载」目录后打开安装镜像。
final class NPUpdater {
    static let shared = NPUpdater()

    /// 一条发布记录
    struct Release {
        let tag: String
        /// 去掉 `v` 前缀的版本号
        let version: String
        let name: String
        /// 发布说明（Markdown 原文）
        let notes: String
        let publishedAt: Date?
        let pageURL: URL
        let dmgURL: URL?
        let isPrerelease: Bool
    }

    enum CheckError: LocalizedError {
        case network(String)
        case badResponse
        case noRelease
        case noDownloadAsset

        var errorDescription: String? {
            switch self {
            case .network(let reason):
                return "网络请求失败：\(reason)"
            case .badResponse:
                return "发布信息格式错误"
            case .noRelease:
                return "暂无发布记录"
            case .noDownloadAsset:
                return "这一版本没有可下载的 dmg"
            }
        }
    }

    /// 当前应用版本（没有 Info.plist 的裸可执行文件按 0.0.0 处理）
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        // 更新检查必须拿到最新内容，不能吃本地缓存
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config)
    }()

    private var downloader: NPDownloader?

    private init() {}

    // MARK: - 拉取发布记录

    /// 先取 Release 接口；为空或失败时，用仓库里的 CHANGELOG.md 兜底。
    /// 结果按版本号从新到旧排序，回调在主线程。
    /// 只认仓库里真实发布的 Release；没有发布时返回空列表，不再回落到 CHANGELOG
    func fetchReleases(from source: NPUpdateSource,
                       completion: @escaping (Result<[Release], Error>) -> Void) {
        fetchJSONReleases(source: source, completion: completion)
    }

    private func fetchJSONReleases(source: NPUpdateSource,
                                   completion: @escaping (Result<[Release], Error>) -> Void) {
        var request = URLRequest(url: source.releasesAPI)
        request.setValue("NotePlus+ 更新检查", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            var result: Result<[Release], Error>
            if let error {
                result = .failure(CheckError.network(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result = .failure(CheckError.network("HTTP \(http.statusCode)"))
            } else if let data, let releases = Self.parseJSONReleases(data, source: source) {
                result = .success(releases)
            } else {
                result = .failure(CheckError.badResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    private static func parseJSONReleases(_ data: Data, source: NPUpdateSource) -> [Release]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var releases: [Release] = []
        for json in list {
            let tag = (json["tag_name"] as? String) ?? (json["name"] as? String) ?? ""
            guard let version = normalized(tag) else { continue }
            let name = (json["name"] as? String) ?? tag
            let notes = (json["body"] as? String) ?? ""
            let dateText = (json["published_at"] as? String) ?? (json["created_at"] as? String) ?? ""
            var dmg: URL?
            for asset in (json["assets"] as? [[String: Any]]) ?? [] {
                guard let raw = asset["browser_download_url"] as? String,
                      let url = URL(string: raw) else { continue }
                if url.pathExtension.lowercased() == "dmg" { dmg = url; break }
            }
            releases.append(Release(
                tag: tag,
                version: version,
                name: name,
                notes: notes,
                publishedAt: formatter.date(from: dateText),
                pageURL: source.resolvedPageURL(raw: json["html_url"] as? String, tag: tag),
                dmgURL: dmg,
                isPrerelease: (json["prerelease"] as? Bool) ?? version.contains("-")
            ))
        }
        return releases.sorted { isNewer($0.version, than: $1.version) }
    }

    // MARK: - 下载安装镜像

    /// 下载指定版本的 dmg 到「下载」目录；进度 0…1，完成后回调文件地址。
    func download(_ release: Release,
                  progress: @escaping (Double) -> Void,
                  completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = release.dmgURL else {
            completion(.failure(CheckError.noDownloadAsset))
            return
        }
        let name = url.lastPathComponent.removingPercentEncoding ?? "NotePlusPlus-\(release.version).dmg"
        let task = NPDownloader()
        downloader = task
        task.start(url: url, fileName: name, progress: progress) { [weak self] result in
            self?.downloader = nil
            completion(result)
        }
    }

    // MARK: - 版本比较

    /// candidate 是否比 current 新。数字段逐位比较，相等时正式版胜过预发布版。
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = components(candidate)
        let rhs = components(current)
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let a = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let b = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if a != b { return a > b }
        }
        if lhs.isPrerelease != rhs.isPrerelease { return !lhs.isPrerelease }
        return false
    }

    private static func components(_ version: String) -> (numbers: [Int], isPrerelease: Bool) {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts.first.map { part in
            part.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        } ?? []
        let prerelease = parts.count > 1 && !parts[1].isEmpty
        return (numbers, prerelease)
    }

    /// `v1.1.0` / `NotePlusPlus-1.1.0` 统一成 `1.1.0`
    private static func normalized(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.firstIndex(where: { $0.isNumber }) else { return nil }
        return String(text[start...])
    }
}

/// dmg 下载器：URLSessionDownloadTask + 进度回调，完成后移动到「下载」目录。
private final class NPDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var fileName = "NotePlusPlus.dmg"
    private var onProgress: ((Double) -> Void)?
    private var onFinish: ((Result<URL, Error>) -> Void)?
    private var finished = false

    func start(url: URL, fileName: String, progress: @escaping (Double) -> Void,
               completion: @escaping (Result<URL, Error>) -> Void) {
        self.fileName = fileName
        self.onProgress = progress
        self.onFinish = completion
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: url).resume()
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        session?.finishTasksAndInvalidate()
        session = nil
        let callback = onFinish
        onFinish = nil
        DispatchQueue.main.async { callback?(result) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let value = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { [weak self] in self?.onProgress?(min(max(value, 0), 1)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // 临时文件在本方法返回后即删除，必须先搬到目标位置
        let base = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dest = base.appendingPathComponent(fileName)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(dest))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
