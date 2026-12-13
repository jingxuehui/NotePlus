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

// MARK: - 原地安装（重启并更新）

/// 重启更新：把下载好的 dmg 交给后台脚本，等主进程退出后挂载、替换 .app、重新打开。
/// 因此第一次用 dmg 拖进「应用程序」之后，后续更新点按钮即可完成，不需要再手动处理 dmg。
enum NPAppInstaller {
    enum InstallError: LocalizedError {
        case notAppBundle
        case notWritable(String)
        case dmgMountFailed(String)
        case appNotFoundInImage
        case scriptFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAppBundle:
                return "当前不是以 .app 方式运行，无法原地替换；请先用 dmg 安装到「应用程序」"
            case .notWritable(let path):
                return "没有写入权限：\(path)，请把 NotePlus+ 放进「应用程序」后再更新"
            case .dmgMountFailed(let reason):
                return "无法挂载安装镜像：\(reason)"
            case .appNotFoundInImage:
                return "安装镜像里没有找到 .app"
            case .scriptFailed(let reason):
                return "无法启动更新脚本：\(reason)"
            }
        }
    }

    /// 当前运行的应用包（裸可执行文件返回 nil，此时只能手动安装）
    static var currentAppURL: URL? {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        return bundle.pathExtension.lowercased() == "app" ? bundle : nil
    }

    /// 下载 + 替换 + 重启是否可用（.app 运行且所在目录可写）
    static var isAvailable: Bool {
        guard let app = currentAppURL else { return false }
        return FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    /// 启动后台更新脚本并立即返回；调用方随后应退出应用。
    /// 脚本会等待本进程结束再动应用包，避免替换正在运行的二进制。
    static func start(dmgURL: URL) throws {
        guard let target = currentAppURL else { throw InstallError.notAppBundle }
        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw InstallError.notWritable(target.path)
        }
        // 先在当前进程里挂载一次，镜像损坏或没有 .app 时立刻报错，免得退出后才发现
        try validateImage(dmgURL)

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let script = workDirectory.appendingPathComponent("install-update.sh")
        try scriptText.write(to: script, atomically: true, encoding: .utf8)
        let log = workDirectory.appendingPathComponent("install-update.log")
        if !fileManager.fileExists(atPath: log.path) {
            _ = fileManager.createFile(atPath: log.path, contents: nil)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            script.path,
            dmgURL.path,
            target.path,
            String(ProcessInfo.processInfo.processIdentifier),
            log.path
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw InstallError.scriptFailed(error.localizedDescription)
        }
    }

    /// 更新脚本与日志放在应用数据目录，方便出问题时排查
    private static var workDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("NotePlusPlus/update", isDirectory: true)
    }

    /// 挂载一次镜像确认能用，然后立刻卸载
    private static func validateImage(_ dmgURL: URL) throws {
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("noteplus-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let attach = run("/usr/bin/hdiutil", [
            "attach", dmgURL.path,
            "-nobrowse", "-readonly", "-noautoopen", "-quiet",
            "-mountpoint", mountPoint.path
        ])
        defer {
            _ = run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
            try? FileManager.default.removeItem(at: mountPoint)
        }
        guard attach.status == 0 else {
            let reason = attach.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw InstallError.dmgMountFailed(reason.isEmpty ? "hdiutil 退出码 \(attach.status)" : reason)
        }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: mountPoint,
            includingPropertiesForKeys: nil
        )) ?? []
        guard contents.contains(where: { $0.pathExtension.lowercased() == "app" }) else {
            throw InstallError.appNotFoundInImage
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// 后台脚本：等主进程退出 → 挂载 dmg → 用新 .app 替换旧包 → 重新打开
    private static let scriptText = #"""
    #!/bin/bash
    # NotePlus+ 更新脚本，由应用在点击「下载并安装」时生成
    # 参数：<dmg> <目标 .app> <进程号> <日志>
    dmg="$1"
    target="$2"
    pid="$3"
    log="$4"

    exec >>"$log" 2>&1
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] 开始更新：$target"

    # 等应用真正退出，最多 60 秒
    for _ in $(seq 1 600); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        echo "应用未退出，放弃更新"
        exit 7
    fi

    mount_point="$(/usr/bin/mktemp -d /tmp/noteplus-update.XXXXXX)" || exit 1
    cleanup() {
        /usr/bin/hdiutil detach "$mount_point" -quiet >/dev/null 2>&1
        /bin/rmdir "$mount_point" 2>/dev/null
    }
    trap cleanup EXIT

    if ! /usr/bin/hdiutil attach "$dmg" -nobrowse -readonly -noautoopen -mountpoint "$mount_point" -quiet; then
        echo "挂载失败"
        exit 2
    fi

    source_app=""
    for candidate in "$mount_point"/*.app; do
        if [ -d "$candidate" ]; then source_app="$candidate"; break; fi
    done
    if [ -z "$source_app" ]; then
        echo "镜像中没有 .app"
        exit 3
    fi

    staged="$target.new-$pid"
    backup="$target.old-$pid"
    /bin/rm -rf "$staged" "$backup"
    if ! /usr/bin/ditto "$source_app" "$staged"; then
        echo "复制新版本失败"
        exit 4
    fi
    /usr/bin/xattr -dr com.apple.quarantine "$staged" >/dev/null 2>&1

    if ! /bin/mv "$target" "$backup"; then
        echo "无法替换：$target 不可写"
        /bin/rm -rf "$staged"
        exit 5
    fi
    if ! /bin/mv "$staged" "$target"; then
        echo "移入新版本失败，已回滚"
        /bin/mv "$backup" "$target"
        exit 6
    fi

    if /usr/bin/open "$target"; then
        /bin/rm -rf "$backup"
        echo "更新完成"
    else
        echo "打开新版本失败，已回滚"
        /bin/rm -rf "$target"
        /bin/mv "$backup" "$target"
        /usr/bin/open "$target"
    fi
    """#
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
